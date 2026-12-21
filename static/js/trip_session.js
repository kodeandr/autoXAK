/* Trip lifecycle: state, checkpointing, start, sensors, finish.
   Owns every interval, listener and IndexedDB write made while recording. */

// ==================== Trip state and timing constants ====================

let currentUserId = localStorage.getItem('autoXAK_user_id') || '';
let currentCarId = localStorage.getItem('autoXAK_selected_car_id') || 'haval_jolion_15t_4wd';
let currentCityFuelRate = Number(localStorage.getItem('autoXAK_fuel_pass')) || (['haval_jolion_15t','haval_jolion_15t_4wd','haval_jolion_15t_fwd'].includes(currentCarId)?8.5:null);
let tripActive = false;
let tripStartTime = 0;
let lastTickMs = 0;
let tripTimerInterval = null;
let telemetryStream = [];
let wakeLock = null;
let activeSessionId = null;
let draftTimerInterval = null;
let lastGpsFixMs = 0;
let startingTrip = false;
let gpsSamples = [], motionSamples = [];
let captureGeoPermission = 'unknown', captureMotionPermission = 'unknown';
let saveActiveDraft = null;
// A checkpoint that is still running must not queue another one: a growing
// stream would otherwise keep IndexedDB busy for the whole trip.
let draftInFlight = null, draftPending = false, draftClosed = false;
let pendingFinishedPayload = null, finishingTrip = false;
let releaseRecordingLock = null;
let estimateController = null, lastEstimateRequestMs = 0;
let recordingOwnerId = null, recordingCarId = null;

// Active trip checkpoint & HUD clock
let draftCheckpointInterval = null;
let hudLastSec = null;
let activeTripTimeSec = 0;
const HUD_TICK_MS = 1000; // HUD text is redrawn once a second, never from devicemotion
const MOTION_MIN_INTERVAL_MS = 20; // devicemotion is sampled at most 50 Hz
const PREVIEW_WINDOW_SAMPLES = 3000; // provisional estimate uses the tail, not the whole trip
const FINISH_TIMEOUT_MS = 20000; // the upload's own deadline; a compressed 20-minute trip needs it
const FINISH_UI_WAIT_MS = 10000; // the summary must appear well before the user gives up
const SAVE_TIMEOUT_MS = 1500; // a blocked IndexedDB write must not stall the finish path

// ==================== Checkpoint helpers ====================

function withTimeout(promise, ms, fallback) {
    return new Promise(resolve => {
        const timer = setTimeout(() => resolve(fallback), ms);
        Promise.resolve(promise).then(value => {clearTimeout(timer); resolve(value);},
            () => {clearTimeout(timer); resolve(fallback);});
    });
}

// One write at a time: the latest request made while a write is running is
// coalesced into a single follow-up instead of growing an unbounded queue.
function flushActiveDraft() {
    if (!saveActiveDraft || draftClosed) return Promise.resolve();
    if (draftInFlight) {draftPending = true; return draftInFlight;}
    draftInFlight = (async () => {
        try {
            do {
                draftPending = false;
                await saveActiveDraft();
            } while (draftPending && !draftClosed);
        } finally {
            draftInFlight = null;
        }
    })();
    return draftInFlight;
}

function haltDraftWrites() {
    draftClosed = true;
    draftPending = false;
    clearInterval(draftCheckpointInterval);
    clearInterval(draftTimerInterval);
    draftCheckpointInterval = draftTimerInterval = null;
}

// The estimate is a bounded tail sample: serialising a whole multi-hour

// ==================== Starting a trip ====================

async function requestStartTrip(forceStartOnDesktop = false) {
    if (tripActive || startingTrip || finishingTrip) return;
    if (pendingFinishedPayload) { await finishActiveTrip(); return; }
    if(currentCityFuelRate===null) {window.alert('Укажите городской расход автомобиля в гараже для расчёта рублей.');window.location.assign('/setup?edit=1');return;}
    let permission = Promise.resolve();
    if (typeof DeviceMotionEvent === 'undefined') {
        captureMotionPermission = 'unsupported';
    } else if (typeof DeviceMotionEvent.requestPermission === 'function' && captureMotionPermission === 'unknown') {
        try {
            // iOS requires this call directly in the button's user gesture.
            permission = DeviceMotionEvent.requestPermission().then(value=>{
                captureMotionPermission = value === 'granted' ? 'granted' : 'denied';
            }).catch(()=>{captureMotionPermission='denied';});
        } catch (_) { captureMotionPermission = 'denied'; }
    } else if (typeof DeviceMotionEvent.requestPermission !== 'function') {
        captureMotionPermission = 'granted';
    }
    // One watch per trip: do not request a separate initial position. GPS
    // and motion permission prompts are independent and may settle later.
    startingTrip = true;
    try {
        const session = await AutoXAKSession.ensureAuthenticated();
        currentUserId = session.userId;
    } catch (_) {
        startingTrip = false;
        window.alert('Не удалось подтвердить вход. Проверьте соединение или войдите заново.');
        return;
    }
    startingTrip = false;
    const start = beginActiveTrip();
    await permission;
    await start;
}

// ==================== Recording lifecycle and sensors ====================

async function beginActiveTrip(restore = null) {
    if (tripActive || startingTrip) return;
    startingTrip = true;

    tripActive = true;
    startingTrip = false;
    activeSessionId = restore?.sessionId || (globalThis.crypto?.randomUUID ? crypto.randomUUID() : 'session_' + Date.now() + '_' + Math.random().toString(36).slice(2));
    const recordingSessionId = activeSessionId;
    recordingOwnerId = restore?.ownerId || currentUserId;
    recordingCarId = restore?.carId || currentCarId;
    if (navigator.locks) {
        const sessionId=activeSessionId;
        const held=new Promise(resolve=>{releaseRecordingLock=resolve;});
        navigator.locks.request('autoxak-recorder:'+sessionId,()=>held).catch(error=>console.warn('[Recording]',error));
    }
    telemetryStream = restore ? (restore.stream || []) : [];
    gpsSamples = []; motionSamples = [];
    captureGeoPermission = 'unknown';
    // A restored draft keeps its original start instant so the HUD clock
    // continues from the elapsed time instead of restarting at 00:00.
    tripStartTime = restore?.startedAtMs || Date.now();
    hudLastSec = null;
    activeTripTimeSec = (restore?.elapsedMs || 0) / 1000;
    draftInFlight = null;
    draftPending = false;
    draftClosed = false;
    saveActiveDraft = () => {
        const draft = {session_id:activeSessionId, user_id:recordingOwnerId, car_id:recordingCarId,
            telemetry_stream:telemetryStream, raw_recording:rawRecording('interrupted'),
            startWallTime:tripStartTime, accumulatedActiveMs:activeTripTimeSec*1000,
            distance_km:liveDistanceKm, smoothScore:100, harshAccelCount:liveHarshStarts,
            harshBrakeCount:liveHarshBrakes, bumpsCount:liveBumpsCount, lastSavingsRub:0,
            created_at: Date.now()};
        // The object store clones the arrays when the transaction starts, so
        // the draft can share them without copying the whole trip per checkpoint.
        return AutoXAKOfflineStore.saveActiveTripDraft(draft).catch(error=>console.warn('[Recording]',error));
    };
    flushActiveDraft();
    // One checkpoint loop is enough: two overlapping intervals doubled the writes.
    draftTimerInterval = null;
    draftCheckpointInterval = setInterval(flushActiveDraft, 5000);
    lastTickMs = tripStartTime;
    currentSpeedMps = 0.0;
    prevGpsLat = null;
    prevGpsLon = null;
    prevGpsTimeMs = null;
    previousNativeSpeedMps = null;
    lastGpsFixMs = 0; currentLat = currentLon = null;
    lastBumpTime = lastEventTime = 0;

    // A restored draft resumes its own counters instead of starting at zero.
    liveDistanceKm = Number(restore?.distanceKm) || 0.0;
    liveBumpsCount = Number(restore?.bumpsCount) || 0;
    liveHarshStarts = Number(restore?.harshAccelCount) || 0;
    liveHarshBrakes = Number(restore?.harshBrakeCount) || 0;
    gravInitialized = false;
    lastMotionMs = 0; shockFiltered = 0; shockArmed = true; shockQuietSince = 0;
    lastEstimateRequestMs = 0;

    setTripGlowState('green');
    document.getElementById('trip-timer-display').innerText = "00:00";
    document.getElementById('trip-live-savings').innerText = '+0.00 ₽';
    document.getElementById('trip-live-savings').title = 'Расчёт по выбранному автомобилю и данным поездки.';
    document.getElementById('trip-live-distance').innerText = "0 км";
    document.getElementById('trip-live-bumps').innerText = "0";
    document.getElementById('trip-live-smooth').innerText = "100/100";
    document.getElementById('pill-net-status').innerHTML = navigator.onLine ? "Интернет<br>подключен" : "Интернет<br>оффлайн";
    document.getElementById('pill-gps-status').innerHTML = "GPS<br>поиск...";

    document.getElementById('active-trip-screen').classList.add('active');

    // The HUD runs on its own 1 Hz loop from the wall clock. Nothing here is
    // driven by sensor callbacks, so the timer keeps ticking at 50 Hz sampling.
    tripTimerInterval = setInterval(() => {
        if (!tripActive) return;
        const elapsedSec = Math.max(0, Math.floor((Date.now() - tripStartTime) / 1000));
        const elapsed = Math.floor(elapsedSec);
        const m = String(Math.floor(elapsed / 60)).padStart(2, '0');
        const s = String(elapsed % 60).padStart(2, '0');
        if (elapsed !== hudLastSec) {
            hudLastSec = elapsed;
            document.getElementById('trip-timer-display').innerText = `${m}:${s}`;
            document.getElementById('trip-live-distance').innerText = formatDistance(liveDistanceKm);
            document.getElementById('trip-live-bumps').innerText = String(liveBumpsCount);
            document.getElementById('trip-live-bumps').title = motionSamples.length
                ? `Датчики: ${motionSamples.length} отсчётов. Вертикальные импульсы; дорожные события подтверждаются после поездки.`
                : 'Ожидаем датчики движения. Проверьте разрешение движения и ориентации.';
            document.getElementById('pill-net-status').innerHTML = navigator.onLine ? "Интернет<br>подключен" : "Интернет<br>оффлайн";
        }

        // Distance is integrated only on actual GPS callbacks, never twice by a timer.
        if (Date.now() - lastGpsFixMs > 5000) {
            currentSpeedMps = 0;
            document.getElementById('pill-gps-status').innerHTML = captureGeoPermission==='denied' ? 'GPS<br>нет доступа'
                : captureGeoPermission==='unsupported' ? 'GPS<br>недоступен'
                : gpsSamples.length && (gpsSamples[gpsSamples.length-1].accuracy_m===null || gpsSamples[gpsSamples.length-1].accuracy_m>50)
                    ? 'GPS<br>неточный' : 'GPS<br>поиск...';
        }
        if (elapsedSec >= 86400) { finishActiveTrip('duration_limit'); return; }

        updateLiveEstimate();
    }, HUD_TICK_MS);

    motionHandler = (event) => {
        if (!tripActive || activeSessionId !== recordingSessionId) return;
        const hasLinear = event.acceleration && ['x','y','z'].every(axis=>Number.isFinite(event.acceleration[axis]));
        const hasGravity = event.accelerationIncludingGravity && ['x','y','z'].every(axis=>Number.isFinite(event.accelerationIncludingGravity[axis]));
        const nowMs = Date.now();
        if (nowMs - tripStartTime >= 86400000) {finishActiveTrip('duration_limit');return;}
        const includesGravity = event.accelerationIncludingGravity && ['x','y','z'].some(axis=>Number.isFinite(event.accelerationIncludingGravity[axis]));
        const source = hasLinear ? event.acceleration : (includesGravity ? event.accelerationIncludingGravity : event.acceleration || {});
        const rotation = event.rotationRate || {};
        const finite = value=>Number.isFinite(value) ? value : null;
        if (!['x','y','z'].some(axis=>Number.isFinite(source[axis])) && !['alpha','beta','gamma'].some(axis=>Number.isFinite(rotation[axis]))) return;
        if (nowMs < tripStartTime || (motionSamples.length && nowMs <= motionSamples[motionSamples.length-1].timestamp_ms)) return;
        // Bound the sampling rate: a device may deliver devicemotion far above
        // 50 Hz, and every extra sample costs memory and upload size.
        if (motionSamples.length && nowMs - motionSamples[motionSamples.length-1].timestamp_ms < MOTION_MIN_INTERVAL_MS) return;
        if (motionSamples.length >= 499999) { finishActiveTrip('duration_limit'); return; }
        motionSamples.push({timestamp_ms:nowMs, event_timestamp_ms:Number.isFinite(event.timeStamp) && event.timeStamp>=0 ? event.timeStamp : null,
            ax:finite(source.x), ay:finite(source.y), az:finite(source.z),
            gx:finite(rotation.beta), gy:finite(rotation.gamma), gz:finite(rotation.alpha),
            acceleration_includes_gravity:!hasLinear && !!includesGravity,
            interval_ms:Number.isFinite(event.interval) && event.interval>=0 ? event.interval : null});
        if (!hasLinear && !hasGravity) return;
        const gravityRaw = hasGravity ? event.accelerationIncludingGravity : null;
        const raw = gravityRaw || event.acceleration || {};
        const rot = event.rotationRate || {};

        const rx = Number(raw.x ?? 0.0);
        const ry = Number(raw.y ?? 0.0);
        const rz = Number(raw.z ?? (gravityRaw ? 9.81 : 0));

        const motionDt = lastMotionMs ? Math.min(0.2,Math.max(0.005,(nowMs-lastMotionMs)/1000)) : 0.02;
        if (lastMotionMs && nowMs-lastMotionMs>2000) {shockFiltered=0;shockArmed=true;}
        lastMotionMs = nowMs;
        // When both streams exist, their difference gives gravity without
        // absorbing real vertical acceleration into an EMA estimate.
        if (hasGravity && hasLinear) {
            gravX = rx-event.acceleration.x;
            gravY = ry-event.acceleration.y;
            gravZ = rz-event.acceleration.z;
            gravInitialized = Math.hypot(gravX,gravY,gravZ)>1;
        } else if (!gravInitialized && hasGravity) {
            gravX = rx; gravY = ry; gravZ = rz;
            gravInitialized = true;
        } else if (hasGravity) {
            const alpha = 1-Math.exp(-motionDt/0.8);
            gravX += alpha*(rx-gravX);
            gravY += alpha*(ry-gravY);
            gravZ += alpha*(rz-gravZ);
        }
        if (!gravInitialized) return;

        const deviceX = hasLinear ? event.acceleration.x : rx-gravX;
        const deviceY = hasLinear ? event.acceleration.y : ry-gravY;
        const deviceZ = hasLinear ? event.acceleration.z : rz-gravZ;
        const norm = Math.hypot(gravX,gravY,gravZ);
        if (!Number.isFinite(norm) || norm<1) return;
        const up = [gravX/norm,gravY/norm,gravZ/norm];
        const reference = Math.abs(up[0])<0.8 ? [1,0,0] : [0,1,0];
        const dot = reference[0]*up[0]+reference[1]*up[1]+reference[2]*up[2];
        const horizontal = reference.map((value,i)=>value-dot*up[i]);
        const hnorm = Math.hypot(...horizontal);
        const forward = horizontal.map(value=>value/hnorm);
        const lateral = [up[1]*forward[2]-up[2]*forward[1],up[2]*forward[0]-up[0]*forward[2],up[0]*forward[1]-up[1]*forward[0]];
        const linear = [deviceX,deviceY,deviceZ];
        const linX = linear.reduce((sum,value,i)=>sum+value*forward[i],0);
        const linY = linear.reduce((sum,value,i)=>sum+value*lateral[i],0);
        // Without OS-provided linear acceleration, gravity magnitude is
        // rotation invariant; an EMA direction alone produces false shocks
        // when the phone changes orientation.
        const linZ = hasLinear ? linear.reduce((sum,value,i)=>sum+value*up[i],0)
            : Math.hypot(rx,ry,rz)-9.80665;
        if ([linX,linY,9.81+linZ].some(value=>!Number.isFinite(value) || Math.abs(value)>200)) return;

        const hasRecentGps = currentLat !== null && currentLon !== null && nowMs - lastGpsFixMs <= 5000;
        if (telemetryStream.length && nowMs / 1000 <= telemetryStream[telemetryStream.length - 1].t) return;
        if (telemetryStream.length >= 499999) { finishActiveTrip('duration_limit'); return; }
        // Сохраняем в поток значения, приведенные к горизонтальному базису для серверного фильтра Баттерворта
        telemetryStream.push({
            t: Number((nowMs / 1000).toFixed(3)),
            ax: Number(linX.toFixed(4)),
            ay: Number(linY.toFixed(4)),
            az: Number((9.81 + linZ).toFixed(4)),
            gx: Number((Number.isFinite(rot.beta) ? rot.beta : 0).toFixed(4)),
            gy: Number((Number.isFinite(rot.gamma) ? rot.gamma : 0).toFixed(4)),
            gz: Number((Number.isFinite(rot.alpha) ? rot.alpha : 0).toFixed(4)),
            speed: hasRecentGps ? Number(currentSpeedMps.toFixed(2)) : 0,
            lat: hasRecentGps ? Number(currentLat.toFixed(6)) : null,
            lon: hasRecentGps ? Number(currentLon.toFixed(6)) : null
        });
        // The server calculates the descriptive smoothness score.

        // Live sensor impulses are visible during a stationary device check.
        // They do not create distance, driving violations or financial credit.
        const previousShock = shockFiltered;
        shockFiltered += (1-Math.exp(-motionDt/0.04))*(linZ-shockFiltered);
        const jerk = (shockFiltered-previousShock)/motionDt;
        if (Math.abs(shockFiltered)<0.5) {
            if (!shockQuietSince) shockQuietSince=nowMs;
            if (nowMs-shockQuietSince>=120) shockArmed=true;
        } else {shockQuietSince=0;}
        const rotating = Math.hypot(...['alpha','beta','gamma'].map(axis=>Number.isFinite(rot[axis])?rot[axis]:0))>45;
        const shock = Math.abs(shockFiltered)>3.5 || (Math.abs(shockFiltered)>0.8 && Math.abs(jerk)>15);
        if (hasRecentGps && currentSpeedMps >= 2.0 && !rotating && shockArmed && shock && nowMs-lastBumpTime>700 && nowMs-tripStartTime>=120) {
            lastBumpTime = nowMs;
            shockArmed=false;
            liveBumpsCount++;
            // The HUD redraws the counter on its next 1 Hz tick.
            return; // Игнорируем продольный отклик во время проезда ямы/лежачего полицейского
        }

        // 2. Детектор резких стартов и торможений по ЧИСТОМУ линейному ускорению
        const horizMag = Math.hypot(linX, linY);
        const signedLong = Math.abs(linX) >= Math.abs(linY) ? linX : linY;

        if (hasRecentGps && currentSpeedMps >= 2.0 && !rotating && horizMag > 2.3 && (nowMs - lastEventTime > 1400)) {
            lastEventTime = nowMs;
            if (signedLong >= 0) liveHarshStarts++; else liveHarshBrakes++;
            // The server calculates the descriptive smoothness score.
            setTripGlowState('red');
        } else if (hasRecentGps && currentSpeedMps >= 2.0 && !rotating && horizMag > 1.4) {
            setTripGlowState('yellow');
        } else if (nowMs - lastEventTime > 1800) {
            setTripGlowState('green');
        }
    };
    window.addEventListener('devicemotion', motionHandler);

    if ('geolocation' in navigator) {
        try {geoWatchId = navigator.geolocation.watchPosition(
            (pos) => {
                if (!tripActive || activeSessionId !== recordingSessionId || !pos || !pos.coords) return;
                const c = pos.coords;
                const nowMs = Math.round(Number(pos.timestamp) || Date.now());
                if (nowMs - tripStartTime >= 86400000) {finishActiveTrip('duration_limit');return;}
                if (nowMs < tripStartTime || nowMs > Date.now() + 1000 || (gpsSamples.length && nowMs <= gpsSamples[gpsSamples.length-1].timestamp_ms)) return;
                if (!Number.isFinite(c.latitude) || !Number.isFinite(c.longitude) || Math.abs(c.latitude)>90 || Math.abs(c.longitude)>180) return;
                if (gpsSamples.length >= 99999) {finishActiveTrip('duration_limit');return;}
                const accuracy = Number.isFinite(c.accuracy) && c.accuracy>=0 && c.accuracy<=100000 ? c.accuracy : null;
                const recordedSpeed = Number.isFinite(c.speed) && c.speed>=0 && c.speed<=150 ? c.speed : null;
                gpsSamples.push({timestamp_ms:nowMs, latitude:c.latitude, longitude:c.longitude,
                    accuracy_m:accuracy, speed_mps:recordedSpeed, speed_source:recordedSpeed===null?'missing':'gps',
                    altitude_m:Number.isFinite(c.altitude) && Math.abs(c.altitude)<=100000 ? c.altitude : null,
                    altitude_accuracy_m:Number.isFinite(c.altitudeAccuracy) && c.altitudeAccuracy>=0 && c.altitudeAccuracy<=100000 ? c.altitudeAccuracy : null,
                    heading_deg:Number.isFinite(c.heading) && c.heading>=0 && c.heading<=360 ? c.heading : null,
                    speed_accuracy_mps:Number.isFinite(c.speedAccuracy) && c.speedAccuracy>=0 && c.speedAccuracy<=150 ? c.speedAccuracy : null});
                captureGeoPermission = 'granted';
                const isAccurateGps = accuracy !== null && accuracy <= 50;
                const nativeSpeed = Number.isFinite(c.speed) && c.speed >= 0 && c.speed <= 75 ? c.speed : null;
                let derivedSpeed = 0;
                if (isAccurateGps) {
                    if (prevGpsLat !== null && prevGpsTimeMs !== null) {
                        const dtGps = (nowMs - prevGpsTimeMs) / 1000;
                        const segKm = haversineKm(prevGpsLat, prevGpsLon, c.latitude, c.longitude);
                        if (dtGps > 0.2 && dtGps <= 10) {
                            const stationary = nativeSpeed !== null && previousNativeSpeedMps !== null && Math.max(nativeSpeed,previousNativeSpeedMps)<0.5;
                            if (!stationary && segKm >= (nativeSpeed!==null && previousNativeSpeedMps!==null ? .0002 : .003) && segKm * 1000 / dtGps <= 75) {
                                liveDistanceKm += segKm;
                                derivedSpeed = segKm * 1000 / dtGps;
                            } else if (segKm * 1000 / dtGps > 75) {
                                currentSpeedMps=0;lastGpsFixMs=0;
                                previousNativeSpeedMps=prevGpsLat=prevGpsLon=prevGpsTimeMs=null;
                                document.getElementById('pill-gps-status').innerHTML='GPS<br>неточный';
                                return;
                            }
                        }
                    }
                    const gpsGapMs = prevGpsTimeMs !== null ? (nowMs - prevGpsTimeMs) : 0;
                    currentLat = prevGpsLat = c.latitude;
                    currentLon = prevGpsLon = c.longitude;
                    prevGpsTimeMs = lastGpsFixMs = nowMs;
                    previousNativeSpeedMps = nativeSpeed;
                    currentSpeedMps = nativeSpeed ?? derivedSpeed;

                    // IMU filter reset across GPS interruption (pause > 1.5s wall gap)
                    if (gpsGapMs > 1500) {
                        shockFiltered = 0;
                        shockQuietSince = 0;
                        shockArmed = true;
                        gravInitialized = false;
                    }
                } else {
                    currentSpeedMps = 0;
                    lastGpsFixMs = 0;
                    previousNativeSpeedMps = prevGpsLat = prevGpsLon = prevGpsTimeMs = null;
                }
                document.getElementById('pill-gps-status').innerHTML = isAccurateGps ? "GPS<br>подключен" : "GPS<br>неточный";
            },
            (error) => {
                if (!tripActive || activeSessionId !== recordingSessionId) return;
                captureGeoPermission = error.code===1?'denied':'unavailable';
                if(error.code===1 || error.code===2) document.getElementById(error.code===1?'modal-geo-denied':'modal-geo-disabled').classList.add('active');
                currentSpeedMps = 0; lastGpsFixMs = 0;
                previousNativeSpeedMps = prevGpsLat = prevGpsLon = prevGpsTimeMs = null;
                document.getElementById('pill-gps-status').innerHTML = error.code===1 ? "GPS<br>нет доступа" : "GPS<br>поиск...";
            },
            { enableHighAccuracy: true, maximumAge: 0, timeout:15000 }
        );} catch (_) {
            captureGeoPermission='unavailable';
            document.getElementById('pill-gps-status').innerHTML='GPS<br>недоступен';
        }
    } else {
        captureGeoPermission = 'unsupported';
        document.getElementById('pill-gps-status').innerHTML = "GPS<br>недоступен";
    }
    if ('wakeLock' in navigator) {
        const sessionId=activeSessionId;
        try {
            const lock = await navigator.wakeLock.request('screen');
            if (tripActive && activeSessionId===sessionId) wakeLock = lock; else await lock.release();
        } catch (_) {}
    }
}

// ==================== Swipe to finish ====================

// ==================== СВАЙП ДЛЯ ЗАВЕРШЕНИЯ ====================
(function initSwipeToStop() {
    const container=document.getElementById('swipe-container'), thumb=document.getElementById('swipe-thumb');
    let pointer=null, start=0, offset=0;
    const maximum=()=>Math.max(1,container.clientWidth-thumb.clientWidth-10);
    thumb.setAttribute('role','button');thumb.tabIndex=0;thumb.setAttribute('aria-label','Завершить поездку');
    thumb.addEventListener('pointerdown', event=>{
        if(pointer!==null || !event.isPrimary || event.button!==0 || finishingTrip || (!tripActive && !pendingFinishedPayload)) return;
        event.preventDefault();pointer=event.pointerId;start=event.clientX;offset=0;
        thumb.setPointerCapture(pointer);thumb.classList.add('dragging');
    });
    thumb.addEventListener('pointermove',event=>{
        if(event.pointerId!==pointer) return;
        offset=Math.max(0,Math.min(maximum(),event.clientX-start));thumb.style.transform=`translateX(${offset}px)`;
    });
    function reset(event,complete=false) {
        if(event.pointerId!==pointer) return;
        const finish=complete && offset>=maximum()*.85;
        const id=pointer;pointer=null;offset=0;
        if(thumb.hasPointerCapture(id)) thumb.releasePointerCapture(id);
        thumb.classList.remove('dragging');thumb.style.transform='translateX(0)';
        if(finish) finishActiveTrip();
    }
    thumb.addEventListener('pointerup',e=>reset(e,true));
    thumb.addEventListener('pointercancel',e=>reset(e));
    thumb.addEventListener('lostpointercapture',e=>reset(e));
    thumb.addEventListener('keydown',e=>{if(['Enter',' '].includes(e.key)){e.preventDefault();finishActiveTrip();}});
})();

// ==================== Finishing a trip ====================

async function finishActiveTrip(endReason='user') {
    if(finishingTrip || (!tripActive && !pendingFinishedPayload)) return;
    finishingTrip=true;tripActive=false;closeGeoModals();

    // 1. Stop every producer synchronously, before any await, so no sensor
    //    callback can append to the stream while it is being finalized.
    if(estimateController){estimateController.abort();estimateController=null;}
    clearInterval(tripTimerInterval);tripTimerInterval=null;
    haltDraftWrites();
    if(motionHandler) window.removeEventListener('devicemotion',motionHandler);
    motionHandler=null;
    if(geoWatchId!==null) navigator.geolocation.clearWatch(geoWatchId);
    geoWatchId=null;
    if(wakeLock){try{wakeLock.release();}catch(_){}wakeLock=null;}

    // 2. Show the finalizing state and yield a frame before the heavy work,
    //    so the tap that ended the trip is visibly acknowledged.
    const swipeContainer=document.getElementById('swipe-container');
    const finishLabel=swipeContainer?.querySelector('.swipe-track-text');
    const previousLabel=finishLabel?.textContent;
    if(swipeContainer) swipeContainer.dataset.finalizing='1';
    if(finishLabel) finishLabel.textContent='Сохраняем поездку…';
    await new Promise(resolve=>requestAnimationFrame(()=>setTimeout(resolve,0)));

    const payload=pendingFinishedPayload || {session_id:activeSessionId,user_id:recordingOwnerId,car_id:recordingCarId,
        telemetry_stream:[...telemetryStream],raw_recording:rawRecording(endReason)};
    pendingFinishedPayload=payload;
    // A checkpoint still writing must not outlive the finish path: wait for
    // it, but never longer than SAVE_TIMEOUT_MS.
    await withTimeout(draftInFlight, SAVE_TIMEOUT_MS, null);

    // Repair the timeline without the cascading drift a "+1 s per bad step"
    // loop produced: one duplicate timestamp used to push every later sample
    // another second, ending hours past the recording and rejected by the API.
    AutoXAKOfflineStore.sanitizeTelemetryPayload(payload);
    const stream = payload.telemetry_stream || [];
    // The 50-point minimum only applies to payloads without a raw recording;
    // padding a raw-backed trip would place points past ended_at_ms.
    if (!payload.raw_recording && stream.length > 0 && stream.length < 50) {
        // Pad short trips with null-point placeholders to meet minimum count
        const lastT = stream[stream.length-1].t;
        for (let i = stream.length; i < 50; i++) {
            stream.push({t: lastT + (i-stream.length+1)*0.001, ax:0, ay:0, az:9.81, gx:0, gy:0, gz:0, speed:0, lat:null, lon:null});
        }
    }

    let localSaved=false, result=null, serverFailure=null;
    // The local queue write is what makes the trip durable; the network call
    // is a fast path that must never hold the interface hostage.
    localSaved = await withTimeout(AutoXAKOfflineStore.savePendingTrip(payload).then(()=>true).catch(error=>{
        console.warn('Trip local persistence failed:',error?.name);return false;}), SAVE_TIMEOUT_MS, false);
    if(navigator.onLine) {
        // The upload itself gets the full deadline, but the interface stops
        // waiting at FINISH_UI_WAIT_MS. A slow but healthy 20-minute upload
        // still lands; a hanging one hands over to the background sync.
        const upload = AutoXAKSession.postGzippedJSON('/api/v1/telemetry/session',payload,
            AutoXAKSession.getAuthHeaders(),FINISH_TIMEOUT_MS);
        const raced = await withTimeout(upload.then(reply=>({reply})).catch(error=>({error})),
            FINISH_UI_WAIT_MS, null);
        if(raced && raced.reply) {
            if(raced.reply.response.ok) result=raced.reply.data;
            else serverFailure=AutoXAKSession.describeFailure(raced.reply.response,raced.reply.data);
        } else if(!raced) {
            // Still in flight: it will either credit the trip or leave it in
            // the queue, so the summary must not claim a server failure.
            upload.then(reply=>{
                if(reply.response.ok && AutoXAKSession.getUserId()===payload.user_id) {
                    AutoXAKOfflineStore.rememberSyncedTrip(reply.data,payload);
                    AutoXAKOfflineStore.removePendingTrip(payload.session_id).catch(()=>{});
                }
            }).catch(()=>{});
        } else if(raced.error && raced.error.name!=='AbortError') {
            serverFailure=AutoXAKSession.describeFailure(null,null);
        }
    }
    if(swipeContainer) delete swipeContainer.dataset.finalizing; // removes the attribute
    if(finishLabel && previousLabel!==undefined) finishLabel.textContent=previousLabel;
    if(!localSaved && !result) {
        finishingTrip=false;
        window.alert('Поездка пока только в памяти этой вкладки: не удалось сохранить её на устройстве и сервере. Не закрывайте вкладку. Восстановите сеть или освободите место и повторите свайп.');
        return;
    }
    // Clear active draft now that trip is completed/queued
    await withTimeout(AutoXAKOfflineStore.clearActiveTripDraft(), SAVE_TIMEOUT_MS, null);
    if(releaseRecordingLock){releaseRecordingLock();releaseRecordingLock=null;}
    pendingFinishedPayload=null;
    if(result) {
        // POST already credited the trip atomically. Keep no second action
        // between the displayed receipt and its credited balance.
        AutoXAKOfflineStore.rememberSyncedTrip(result,payload);
        try {await AutoXAKOfflineStore.removePendingTrip(payload.session_id);} catch(_) {}
    }
    lastFinishedSessionId=result?.session_id || payload.session_id;
    finishedResult=result;
    document.getElementById('active-trip-screen').classList.remove('active');
    showTripSummary(result || {session_id:payload.session_id,cost_savings_rub:null,
        duration_seconds:(payload.raw_recording.ended_at_ms-payload.raw_recording.started_at_ms)/1000,
        distance_km:gpsSamples.length>1?liveDistanceKm:null},payload,!result,serverFailure);
    finishingTrip=false;
    // A trip that only reached the local queue is uploaded now that the
    // summary is on screen, instead of delaying the receipt.
    if(!result && localSaved && navigator.onLine && !serverFailure) AutoXAKOfflineStore.syncPendingTrips().catch(()=>{});
}
