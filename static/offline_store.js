/** Pending trips are acknowledged only after the IndexedDB transaction commits. */
const AutoXAKOfflineStore = window.AutoXAKOfflineStore = (() => {
    const DB_NAME = 'autoXAK_storage', STORE = 'pending_trips', CONTROLS = 'pending_controls', ACTIVE_STORE = 'active_trip_draft';
    let opening = null, syncing = null;

    // ==================== Payload sanitisation ====================
    // iOS Safari hands us duplicate timestamps (Date.now() has 1 ms resolution
    // and devicemotion arrives in bursts) and GPS fixes that can land outside
    // the recording window. The server rejects both, so repair them here, where
    // we still know the intended order. This runs on the finish path *and* on
    // every retry of a trip that has been sitting in IndexedDB.
    // The server rejects a step below 1 ms and a gap above 2 s. Sit safely
    // inside both bounds: a repair step of exactly 0.001 can land a float
    // hair under the threshold once the payload is rescaled.
    const MIN_DT_SEC = 0.002;
    const MAX_DT_SEC = 1.0;
    const MAX_SESSION_SEC = 86400;

    function finiteOrNull(value) {
        return Number.isFinite(value) ? value : null;
    }

    // Keep a strictly increasing, bounded timeline without the cascading drift
    // that a "+1 s on every bad step" repair produces: one duplicate used to
    // push every later sample another second, ending hours past the trip.
    function repairTimeline(stream, startSec, endSec) {
        let previous = null;
        for (const point of stream) {
            const t = Number(point.t);
            if (previous === null) {
                // The first sample anchors the timeline; it has no predecessor
                // to measure a step against.
                point.t = Number.isFinite(t) ? t : startSec;
                previous = point.t;
                continue;
            }
            point.t = Number.isFinite(t) ? t : previous + MIN_DT_SEC;
            if (point.t <= previous) point.t = previous + MIN_DT_SEC;
            else if (point.t - previous > MAX_DT_SEC) point.t = previous + MAX_DT_SEC;
            previous = point.t;
        }
        if (!stream.length) return stream;
        // A late clock step can still leave the tail past the recording end;
        // squeeze the whole timeline into the window instead of truncating it,
        // so every sample survives with its relative spacing intact.
        const first = stream[0].t, last = stream[stream.length - 1].t;
        const room = Math.max(0, Math.min(endSec - startSec, MAX_SESSION_SEC));
        if (last - first > room || last > endSec) {
            const span = last - first;
            const scale = span > 0 ? Math.min(1, room / span) : 0;
            for (const point of stream) point.t = startSec + (point.t - first) * scale;
            // Scaling can re-introduce sub-millisecond ties on a dense stream.
            let prev = -Infinity;
            for (const point of stream) {
                if (point.t <= prev) point.t = prev + MIN_DT_SEC;
                prev = point.t;
            }
        }
        return stream;
    }

    // Order and bound integer timestamps. Points that cannot fit are dropped:
    // clamping them onto the ceiling would create duplicates, which the server
    // rejects just as firmly as an out-of-range point.
    function clampPoints(points, key, low, high) {
        let previous = low - 1;
        let write = 0;
        for (let read = 0; read < points.length; read++) {
            const point = points[read];
            let value = Number(point[key]);
            if (!Number.isFinite(value)) value = previous + 1;
            value = Math.round(value);
            if (value <= previous) value = previous + 1;
            if (value > high) continue;          // no room left in the interval
            point[key] = value;
            previous = value;
            points[write++] = point;
        }
        points.length = write;
        return points;
    }

    // GPS/motion axes are validated against physical ranges; a single NaN from
    // a flaky sensor must not reject the whole trip.
    function scrubAxes(points) {
        for (const point of points) {
            for (const axis of ['ax', 'ay', 'az', 'gx', 'gy', 'gz']) {
                if (axis in point) point[axis] = finiteOrNull(point[axis]);
            }
        }
    }

    // speed_source must be 'missing' exactly when speed_mps is null, and
    // 'derived' still requires a speed. A legacy queued record can disagree.
    function scrubSpeedSource(points) {
        for (const point of points) {
            const speed = finiteOrNull(point.speed_mps);
            point.speed_mps = speed;
            point.speed_source = speed === null ? 'missing' : 'gps';
        }
    }

    function sanitizeTelemetryPayload(payload) {
        if (!payload || typeof payload !== 'object') return payload;
        const stream = Array.isArray(payload.telemetry_stream) ? payload.telemetry_stream : [];
        const raw = payload.raw_recording;
        let startSec = Number.isFinite(raw?.started_at_ms) ? raw.started_at_ms / 1000 : (stream[0]?.t ?? 0);
        let endSec = Number.isFinite(raw?.ended_at_ms) ? raw.ended_at_ms / 1000 : (stream[stream.length - 1]?.t ?? startSec);
        if (!(endSec > startSec)) endSec = startSec + Math.max(MIN_DT_SEC, (stream[stream.length - 1]?.t ?? startSec) - startSec);
        repairTimeline(stream, startSec, endSec);
        // A restored draft can carry a stream that starts before the recording
        // window even when its tail is inside it; shift the whole stream in.
        if (stream.length && stream[0].t < startSec) {
            const shift = startSec - stream[0].t;
            for (const point of stream) point.t += shift;
            if (stream[stream.length - 1].t > endSec) repairTimeline(stream, startSec, endSec);
        }
        if (raw && typeof raw === 'object') {
            const low = Math.round(startSec * 1000), high = Math.round(endSec * 1000);
            if (Array.isArray(raw.gps)) {
                clampPoints(raw.gps, 'timestamp_ms', low, high);
                scrubSpeedSource(raw.gps);
            }
            if (Array.isArray(raw.motion)) {
                clampPoints(raw.motion, 'timestamp_ms', low, high);
                scrubAxes(raw.motion);
            }
        }
        return payload;
    }

    function openDB() {
        if (opening) return opening;
        opening = new Promise((resolve, reject) => {
            const request = indexedDB.open(DB_NAME, 3);
            request.onupgradeneeded = (event) => {
                const db = request.result;
                const oldVersion = event.oldVersion || 0;
                // Add missing object stores without recreating existing ones
                if (!db.objectStoreNames.contains(CONTROLS)) {
                    db.createObjectStore(CONTROLS, {keyPath: "session_id"});
                }
                if (!db.objectStoreNames.contains(STORE)) {
                    const store = db.createObjectStore(STORE, {keyPath: 'session_id'});
                    store.createIndex('status', 'status');
                    store.createIndex('created_at', 'created_at');
                }
                if (!db.objectStoreNames.contains(ACTIVE_STORE)) {
                    db.createObjectStore(ACTIVE_STORE, {keyPath: 'session_id'});
                }
                // Future version migrations can be added here based on oldVersion:
                // if (oldVersion < 3) { ... }
            };
            request.onsuccess = () => {
                const db = request.result;
                db.onversionchange = () => { db.close(); opening = null; };
                resolve(db);
            };
            request.onerror = () => { opening = null; reject(request.error); };
            request.onblocked = () => { opening = null; reject(new Error('IndexedDB is blocked by another tab')); };
        });
        return opening;
    }

    async function transaction(mode, operation, name = STORE) {
        const db = await openDB();
        return new Promise((resolve, reject) => {
            const tx = db.transaction(name, mode);
            let result;
            const request = operation(tx.objectStore(name));
            request.onsuccess = () => { result = request.result; };
            tx.oncomplete = () => resolve(result);
            tx.onerror = () => reject(tx.error || request.error);
            tx.onabort = () => reject(tx.error || new Error('IndexedDB transaction aborted'));
        });
    }

    async function saveActiveTripDraft(draft) {
        return transaction('readwrite', store => store.put({...draft, created_at: Date.now()}), ACTIVE_STORE);
    }
    async function getActiveTripDraft() {
        const all = await transaction('readonly', store => store.getAll(), ACTIVE_STORE);
        return all?.[0] || null;
    }
    async function clearActiveTripDraft() {
        const all = await transaction('readonly', store => store.getAll(), ACTIVE_STORE);
        if (all && all.length > 0) {
            return transaction('readwrite', store => store.delete(all[0].session_id), ACTIVE_STORE);
        }
    }
    function savePendingTrip(payload) {
        return transaction('readwrite', store => store.put({...payload, created_at: Date.now(), status: 'PENDING'}));
    }
    async function saveDraftTrip(payload) {
        const db = await openDB();
        return new Promise((resolve, reject) => {
            const tx = db.transaction(STORE, 'readwrite'), store = tx.objectStore(STORE);
            const request = store.get(payload.session_id);
            request.onsuccess = () => {
                // A delayed write from another tab must not undo finalization.
                if (request.result?.status !== 'PENDING') store.put({...payload, created_at:Date.now(), status:'RECORDING'});
            };
            tx.oncomplete = resolve;
            tx.onerror = tx.onabort = () => reject(tx.error || new Error('Draft save failed'));
        });
    }
    async function recoverInterruptedTrips() {
        const drafts = await transaction('readonly', store => store.index('status').getAll('RECORDING'));
        let active = new Set();
        if (navigator.locks) {
            try {
                const locks = await navigator.locks.query();
                active = new Set([...locks.held,...locks.pending].map(lock=>lock.name));
            } catch (_) {return;}
        }
        for (const draft of drafts || []) {
            if (active.has('autoxak-recorder:'+draft.session_id)) continue;
            if (draft.user_id === AutoXAKSession.getUserId() && (draft.raw_recording || (Array.isArray(draft.telemetry_stream) && draft.telemetry_stream.length >= 50))) await savePendingTrip(draft);
        }
    }
    function removePendingTrip(id) { return transaction('readwrite', store => store.delete(id)); }
    async function getPendingTrips() {
        const all = await transaction('readonly', store => store.index('status').getAll('PENDING'));
        const owner = AutoXAKSession.getUserId();
        return (all || []).filter(trip => trip.user_id === owner);
    }
    async function reassignOwner(previous, next) {
        if (AutoXAKSession.getUserId() !== previous) throw new Error('Session changed during account merge');
        const db = await openDB();
        await new Promise((resolve, reject) => {
            const tx = db.transaction([STORE, CONTROLS], 'readwrite');
            for (const name of [STORE, CONTROLS]) {
                const request = tx.objectStore(name).openCursor();
                request.onsuccess = () => {
                    const cursor = request.result;
                    if (!cursor) return;
                    if (cursor.value.user_id === previous) cursor.update({...cursor.value, user_id: next});
                    cursor.continue();
                };
            }
            tx.oncomplete = resolve;
            tx.onerror = tx.onabort = () => reject(tx.error || new Error('Account merge storage failed'));
        });
    }
    async function savePendingControl(session_id, value) {
        const revision = globalThis.crypto?.randomUUID ? crypto.randomUUID() : `${Date.now()}:${Math.random()}`;
        return transaction('readwrite', store => store.put({session_id, user_id: AutoXAKSession.getUserId(), value, revision}), CONTROLS);
    }
    async function acknowledgeControl(control) {
        const db = await openDB();
        return new Promise((resolve, reject) => {
            const tx = db.transaction(CONTROLS, 'readwrite'), store = tx.objectStore(CONTROLS);
            const request = store.get(control.session_id);
            request.onsuccess = () => {
                const current = request.result;
                if (current && current.user_id === control.user_id && current.revision === control.revision && current.value === control.value) store.delete(control.session_id);
            };
            tx.oncomplete = resolve;
            tx.onerror = tx.onabort = () => reject(tx.error || new Error('Control acknowledgement failed'));
        });
    }
    async function syncControls(owner) {
        const controls = await transaction('readonly', store => store.getAll(), CONTROLS);
        for (const control of controls || []) {
            if (control.user_id !== owner || AutoXAKSession.getUserId() !== owner) continue;
            const {response} = await AutoXAKSession.fetchJSON(`/api/v1/trips/${encodeURIComponent(control.session_id)}/board-computer`, {method: 'POST',
                headers: {'Content-Type': 'application/json', ...AutoXAKSession.getAuthHeaders()},
                body: JSON.stringify({board_computer_consumption_l100km: control.value})});
            if (response.ok) await acknowledgeControl(control);
            else if ([401,403,429].includes(response.status) || response.status >= 500) break;
        }
    }
    async function countPendingTrips() { return (await getPendingTrips()).length; }

    function rememberSyncedTrip(result, trip) {
        if (AutoXAKSession.getUserId() !== trip.user_id) return;
        try {
            const offline = JSON.parse(localStorage.getItem('autoXAK_offline_trips') || '[]');
            localStorage.setItem('autoXAK_offline_trips', JSON.stringify(offline.filter(item => item.session_id !== trip.session_id)));
            const map = JSON.parse(localStorage.getItem('autoXAK_trip_details_map') || '{}');
            const details = {user_id:trip.user_id, session_id:result.session_id,
                created_at:new Date(trip.raw_recording?.started_at_ms ?? trip.created_at ?? Date.now()).toISOString(),
                duration_seconds:result.duration_seconds, distance_km:result.distance_km,
                total_savings_rub:result.cost_savings_rub, hard_accel_count:result.harsh_accel_count,
                hard_brake_count:result.harsh_brake_count, bumps_count:result.road_anomalies_count,
                smooth_score:result.smooth_score, idle_minutes:Math.round((result.traffic_jam_seconds || 0)/60), capture_quality:result.metrics?.capture_quality,math_status:result.metrics?.math_status};
            if (trip.session_id !== result.session_id) delete map[trip.session_id];
            map[result.session_id] = details;
            localStorage.setItem('autoXAK_trip_details_map', JSON.stringify(map));
            const archive = JSON.parse(localStorage.getItem('autoXAK_local_history') || '[]');
            localStorage.setItem('autoXAK_local_history', JSON.stringify([details,...archive.filter(item=>item.user_id===trip.user_id && ![trip.session_id,result.session_id].includes(item.session_id))]));
        } catch (_) { /* The server acknowledgement remains authoritative if cache storage is full. */ }
    }

    async function synchronize(callbacks) {
        if (!navigator.onLine) return;
        const owner = AutoXAKSession.getUserId();
        for (const trip of await getPendingTrips()) {
            if (owner !== AutoXAKSession.getUserId()) break;
            try {
                const {created_at, status, attempts, ...stored} = trip;
                // A trip queued by an older build may carry a timeline the
                // server now rejects; repair it before every retry.
                const payload = sanitizeTelemetryPayload(stored);
                // Compress the retry too: a queued 20-minute trip is the same
                // megabytes as a fresh one, and this runs on a mobile uplink.
                const {response, data:result} = await AutoXAKSession.postGzippedJSON(
                    '/api/v1/telemetry/session', payload, AutoXAKSession.getAuthHeaders(), 45000);
                if (!response.ok) {
                    // Retain a rejected record without preventing independent trips
                    // from syncing. Stop on authentication/rate/server failures.
                    if ([400,409,413,422].includes(response.status)) continue;
                    break;
                }
                await removePendingTrip(trip.session_id);
                rememberSyncedTrip(result, trip);
                if (owner === AutoXAKSession.getUserId() && callbacks.onTripSynced) await callbacks.onTripSynced(result, trip);
            } catch (_) { break; }
        }
        try { await syncControls(owner); } catch (_) {}
        if (owner === AutoXAKSession.getUserId() && callbacks.onSyncComplete) await callbacks.onSyncComplete();
    }
    function syncPendingTrips(callbacks = {}) {
        if (!syncing) {
            const owner = AutoXAKSession.getUserId();
            const run = () => synchronize(callbacks);
            syncing = (navigator.locks ? navigator.locks.request('autoxak-sync:'+owner, run) : run()).finally(() => { syncing = null; });
        }
        return syncing;
    }
    return {rememberSyncedTrip, reassignOwner, savePendingControl, saveDraftTrip, recoverInterruptedTrips, savePendingTrip, removePendingTrip, getPendingTrips, countPendingTrips, syncPendingTrips, saveActiveTripDraft, getActiveTripDraft, clearActiveTripDraft, sanitizeTelemetryPayload};
})();
