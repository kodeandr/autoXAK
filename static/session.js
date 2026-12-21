/** Authentication and service-worker lifecycle shared by all pages. */
// First-touch attribution: ?ref= is read before any redirect or guest creation and never overwritten.
(() => {
    try {
        const params = new URLSearchParams(window.location.search);
        const ref = (params.get('ref') || '').trim();
        if (ref && /^[A-Za-z0-9_\-]{1,64}$/.test(ref) && !localStorage.getItem('autoxak_initial_ref')) {
            localStorage.setItem('autoxak_initial_ref', ref);
        }
        // Internal browsers stay excluded after redirects, reloads and account upgrades.
        if (params.get('internal_test') === '1') localStorage.setItem('autoxak_internal_test', '1');
        if (!localStorage.getItem('autoxak_browser_session_id')) {
            localStorage.setItem('autoxak_browser_session_id', 'b_' + (crypto.randomUUID ? crypto.randomUUID().replace(/-/g, '').slice(0, 24) : Math.random().toString(36).slice(2, 14)));
        }
    } catch (_) { /* storage may be unavailable */ }
})();
const AutoXAKSession = window.AutoXAKSession = (() => {
    let authentication = null;
    let profileSync = null;
    const key = (name) => `autoXAK_${name}`;
    const getToken = () => localStorage.getItem(key('jwt_token')) || '';
    const getUserId = () => localStorage.getItem(key('user_id')) || '';

    // The deadline covers the response body as well as connection setup.
    async function fetchJSON(url, options = {}, timeoutMs = 8000) {
        const controller = new AbortController();
        const abort = () => controller.abort();
        if (options.signal?.aborted) abort();
        else options.signal?.addEventListener('abort', abort, {once:true});
        const timeout = setTimeout(abort, timeoutMs);
        try {
            const response = await fetch(url, {...options, signal:controller.signal});
            const data = await response.json().catch(error=>{
                if (controller.signal.aborted || !(error instanceof SyntaxError)) throw error;
                return null;
            });
            return {response, data};
        } finally {
            clearTimeout(timeout);
            options.signal?.removeEventListener('abort', abort);
        }
    }

    // A finished trip is megabytes of JSON. Compress it when the browser can,
    // and fall back to plain JSON if anything about gzip is unavailable, so a
    // slow uplink costs seconds rather than a timeout.
    async function postGzippedJSON(url, payload, headers = {}, timeoutMs = 20000) {
        const json = JSON.stringify(payload);
        const canGzip = typeof CompressionStream === 'function';
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), timeoutMs);
        try {
            if (canGzip) {
                try {
                    const body = await new Response(
                        new Blob([json]).stream().pipeThrough(new CompressionStream('gzip'))
                    ).arrayBuffer();
                    const response = await fetch(url, {method: 'POST', signal: controller.signal,
                        headers: {...headers, 'Content-Type': 'application/json', 'Content-Encoding': 'gzip'},
                        body});
                    return {response, data: await response.json().catch(() => null), compressed: true};
                } catch (error) {
                    // A rejected gzip request (old proxy, no decompressor) must
                    // not lose the trip: retry uncompressed once.
                    if (controller.signal.aborted) throw error;
                }
            }
            const response = await fetch(url, {method: 'POST', signal: controller.signal,
                headers: {...headers, 'Content-Type': 'application/json'}, body: json});
            return {response, data: await response.json().catch(() => null), compressed: false};
        } finally {
            clearTimeout(timeout);
        }
    }

    // Turn a failed response into a truthful line for the interface: the HTTP
    // status and the server's own reason, never "no network" for a 4xx/5xx.
    function describeFailure(response, data) {
        const status = response?.status ?? 0;
        let reason = '';
        if (data && typeof data === 'object') {
            if (Array.isArray(data.detail) && data.detail.length) {
                const first = data.detail[0] || {};
                reason = first.msg || first.type || '';
            } else if (typeof data.detail === 'string') reason = data.detail;
            else if (typeof data.message === 'string') reason = data.message;
        }
        const label = status ? `Ошибка сервера (HTTP ${status})` : 'Сервер недоступен';
        return reason ? `${label}: ${String(reason).slice(0, 160)}` : label;
    }

    function usableToken(token, userId) {
        try {
            const part = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
            const claims = JSON.parse(atob(part.padEnd(Math.ceil(part.length / 4) * 4, '=')));
            return claims.sub === userId && Number.isFinite(claims.exp) && claims.exp * 1000 > Date.now();
        } catch (_) { return false; }
    }

    function storeSession(data) {
        const previous = getUserId();
        if (previous && previous !== data.user_id) {
            for (const name of ['trip_details_map', 'offline_trips', 'local_history', 'profile', 'car_id', 'car_name', 'selected_car_id', 'selected_car_name', 'pending_profile', 'fuel_price', 'fuel_pass', 'dashboard_cache', 'unclaimed_summary', 'progress_cache']) {
                localStorage.removeItem(key(name));
            }
        }
        localStorage.setItem(key('jwt_token'), data.token);
        localStorage.setItem(key('user_id'), data.user_id);
        localStorage.setItem(key('is_guest'), String(data.is_guest !== false));
        localStorage.setItem(key('user_name'), data.name || 'Гость');
        // Associate the anonymous landing visit with the authenticated identity.
        trackPageVisit();
        return {token: data.token, userId: data.user_id, isGuest: data.is_guest !== false, name: data.name || 'Гость'};
    }

    async function serverAcceptsToken(token) {
        if (!navigator.onLine) return true;
        try {
            const {response, data} = await fetchJSON('/api/v1/auth/me', {
                headers: {'Authorization': `Bearer ${token}`},
                cache: 'no-store'
            }, 5000);
            if (response.ok && getToken() === token && data.user_id === getUserId() && usableToken(data.token, data.user_id)) {
                localStorage.setItem(key('jwt_token'), data.token);
            }
            // Only an explicit rejection invalidates the local session. Network
            // outages and server failures must preserve offline recording access.
            return response.status !== 401;
        } catch (_) { return true; }
    }

    async function authenticate(options) {
        const token = getToken(), userId = getUserId();
        if (usableToken(token, userId) && await serverAcceptsToken(token)) {
            return {token:getToken(), userId, isGuest: localStorage.getItem(key('is_guest')) !== 'false', name: localStorage.getItem(key('user_name')) || 'Гость'};
        }
        localStorage.removeItem(key('jwt_token'));
        if (userId && !options.newGuest) {
            if (navigator.onLine) window.location.replace('/login');
            throw new Error('Для восстановления сессии необходимо войти заново');
        }
        if (!options.newGuest) {window.location.replace('/login');throw new Error('Выберите способ входа');}
        const {response, data} = await fetchJSON('/api/v1/auth/guest', {method: 'POST', headers: {'Content-Type': 'application/json'},
            body: JSON.stringify({ref: initialRef() || null, browser_session_id: browserSessionId() || null, internal_test: isInternalTest()})});
        if (!response.ok) throw new Error(`Не удалось создать сессию: HTTP ${response.status}`);
        return storeSession(data);
    }

    function ensureAuthenticated(options = {}) {
        if (!authentication) {
            authentication = authenticate(options).finally(() => { authentication = null; });
        }
        return authentication;
    }

    function getAuthHeaders() {
        const token = getToken();
        return token ? {'Authorization': `Bearer ${token}`} : {};
    }

    async function syncProfileOnce() {
        const saved = localStorage.getItem(key('pending_profile'));
        if (!saved) return true;
        try {
            const pending = JSON.parse(saved);
            if (pending.user_id !== getUserId() || !navigator.onLine) return false;
            const {response} = await fetchJSON(`/api/v1/users/${encodeURIComponent(pending.user_id)}/profile`, {
                method:'POST', headers:{'Content-Type':'application/json', ...getAuthHeaders()},
                body:JSON.stringify(pending)});
            if (!response.ok) return false;
            if (localStorage.getItem(key('pending_profile')) === saved) localStorage.removeItem(key('pending_profile'));
            return true;
        } catch (_) {return false;}
    }
    function syncPendingProfile() {
        if (!profileSync) {
            const owner=getUserId();
            const run=async()=>{
                while (localStorage.getItem(key('pending_profile'))) {
                    if (owner!==getUserId() || !(await syncProfileOnce())) return false;
                }
                return true;
            };
            profileSync=(navigator.locks ? navigator.locks.request('autoxak-profile:'+owner,run) : run()).finally(()=>{profileSync=null;});
        }
        return profileSync;
    }
    async function saveProfile(payload) {
        if (payload.user_id !== getUserId()) throw new Error('Session changed during profile save');
        localStorage.setItem(key('pending_profile'), JSON.stringify(payload));
        return syncPendingProfile();
    }

    const initialRef = () => { try { return localStorage.getItem('autoxak_initial_ref') || ''; } catch (_) { return ''; } };
    const browserSessionId = () => { try { return localStorage.getItem('autoxak_browser_session_id') || ''; } catch (_) { return ''; } };
    const isInternalTest = () => { try { return localStorage.getItem('autoxak_internal_test') === '1'; } catch (_) { return false; } };
    // Fire-and-forget: experiment telemetry must never break the product flow.
    function trackEvent(eventType, extra = {}) {
        try {
            const body = {...extra, event_type: eventType, browser_session_id: browserSessionId() || null,
                initial_ref: initialRef() || null, internal_test: isInternalTest()};
            return fetch('/api/v1/experiment/event', {method: 'POST', keepalive: true,
                headers: {'Content-Type': 'application/json', ...getAuthHeaders()}, body: JSON.stringify(body)}).catch(() => {});
        } catch (_) { return Promise.resolve(); }
    }
    async function getExperimentStatus() {
        try {
            const {response, data} = await fetchJSON('/api/v1/experiment/status', {headers: getAuthHeaders(), cache: 'no-store'}, 5000);
            return response.ok ? data : null;
        } catch (_) { return null; }
    }
    // Retry failed visits and re-associate after login; exports deduplicate by browser ID.
    function trackPageVisit() {
        try {
            const marker = (getUserId() || 'anonymous') + (isInternalTest() ? ':internal' : '');
            if (localStorage.getItem('autoxak_page_visit_sent') === marker) return;
            trackEvent('page_visit').then(response => {
                if (response?.ok) localStorage.setItem('autoxak_page_visit_sent', marker);
            }).catch(() => {});
        } catch (_) {}
    }
    trackPageVisit();

    function clearSession() {
        for (const name of ['jwt_token', 'user_id', 'is_guest', 'user_name', 'trip_details_map', 'offline_trips', 'local_history', 'profile', 'car_id', 'car_name', 'selected_car_id', 'selected_car_name', 'pending_profile', 'fuel_price', 'fuel_pass', 'dashboard_cache', 'unclaimed_summary', 'progress_cache']) localStorage.removeItem(key(name));
    }

    async function loginWithYandex() {
        const token = getToken();
        const accepted = usableToken(token, getUserId()) && await serverAcceptsToken(token);
        if (!accepted) localStorage.removeItem(key('jwt_token'));
        if (accepted && !(await syncPendingProfile())) throw new Error("Сначала синхронизируйте изменения автомобиля");
        const {response, data} = await fetchJSON('/api/v1/auth/yandex/login', {
            method: 'POST', headers: usableToken(getToken(), getUserId()) ? getAuthHeaders() : {}
        });
        if (!response.ok) throw new Error('Вход через Яндекс сейчас недоступен');
        window.location.assign(data.url);
    }

    async function registerServiceWorker() {
        if (!('serviceWorker' in navigator)) return;
        // A new shell must take effect, but never by throwing away a trip that
        // is being recorded or whose upload is still in flight. The very first
        // controller is the initial install, not an update: reloading then
        // would interrupt whatever navigation the user just started.
        const hasActiveWork = () => (typeof tripActive !== 'undefined' && tripActive)
            || (typeof finishingTrip !== 'undefined' && finishingTrip);
        let hadController = !!navigator.serviceWorker.controller;
        let reloading = false;
        navigator.serviceWorker.addEventListener('controllerchange', () => {
            if (!hadController) { hadController = true; return; }
            if (reloading || hasActiveWork()) return;
            reloading = true;
            location.reload();
        });
        try {
            const registrations = await navigator.serviceWorker.getRegistrations();
            for (const registration of registrations) {
                const worker = registration.active || registration.waiting || registration.installing;
                if (worker && new URL(worker.scriptURL).pathname === '/static/sw.js') await registration.unregister();
            }
            await navigator.serviceWorker.register('/sw.js', {scope: '/'});
        } catch (error) { console.warn('[PWA]', error); }
    }
    if (document.readyState === 'complete') registerServiceWorker();
    else window.addEventListener('load', registerServiceWorker, {once: true});

    return {fetchJSON, postGzippedJSON, describeFailure, trackEvent, getExperimentStatus, initialRef, saveProfile, syncPendingProfile, adoptSession: storeSession, ensureAuthenticated, clearSession, loginWithYandex, getAuthHeaders, getUserId, getToken,
            isGuest: () => localStorage.getItem(key('is_guest')) !== 'false'};
})();
