/* Sensor ingestion: the raw recording snapshot, the bounded provisional
   estimate and the interruption hooks. */

// ==================== Recording snapshot and interruption hooks ====================

function rawRecording(endReason = 'user') {
    const end=Math.max(Date.now(), tripStartTime, gpsSamples[gpsSamples.length-1]?.timestamp_ms || 0, motionSamples[motionSamples.length-1]?.timestamp_ms || 0);
    return {
        started_at_ms: tripStartTime,
        ended_at_ms: Math.min(end,tripStartTime+86400000),
        gps: [...gpsSamples], motion: [...motionSamples], end_reason: end>tripStartTime+86400000?'duration_limit':endReason,
        permissions: {motion: captureMotionPermission, geolocation: captureGeoPermission},
        device: {app_version:'2.0.0', user_agent:navigator.userAgent.slice(0,1000)}
    };
}

document.addEventListener('visibilitychange', () => {
    if (tripActive && document.hidden) flushActiveDraft();
    if (tripActive && !document.hidden && 'wakeLock' in navigator && (!wakeLock || wakeLock.released)) {
        const sessionId=activeSessionId;
        navigator.wakeLock.request('screen').then(lock=>{if(tripActive && activeSessionId===sessionId) wakeLock=lock; else lock.release();}).catch(()=>{});
    }
});
window.addEventListener('pagehide', () => {if (tripActive) flushActiveDraft();});

// ==================== Sensor state ====================

let currentSpeedMps = 0.0;
let currentLat = null;
let currentLon = null;
let prevGpsLat = null;
let prevGpsLon = null;
let prevGpsTimeMs = null;
let previousNativeSpeedMps = null;

// Живые счетчики поездки
let liveDistanceKm = 0.0;
let liveBumpsCount = 0;
let liveHarshStarts = 0;
let liveHarshBrakes = 0;
let lastBumpTime = 0;
let lastEventTime = 0;

// Экспоненциальный фильтр вектора гравитации (EMA LPF) для защиты от наклона телефона в держателе
let gravX = 0.0, gravY = 0.0, gravZ = 9.81;
let gravInitialized = false;
let lastMotionMs = 0, shockFiltered = 0, shockArmed = true, shockQuietSince = 0;

let motionHandler = null;
let geoWatchId = null;

// ==================== Bounded provisional estimate ====================

// trip inside the 1 Hz HUD tick is what made the timer stutter.
function previewSamples() {
    const end = telemetryStream.length;
    const start = Math.max(0, end - PREVIEW_WINDOW_SAMPLES);
    let firstGps = -1;
    for (let i = start; i < end; i++) {
        if (telemetryStream[i].lat !== null && telemetryStream[i].lon !== null) {firstGps = i; break;}
    }
    if (firstGps < 0) return null;
    const usable = telemetryStream.slice(firstGps, end);
    if (usable.length < 50) return null;
    let withGps = 0;
    for (let i = 0; i < usable.length; i++) if (usable[i].lat !== null && usable[i].lon !== null) withGps++;
    if (withGps / usable.length < 0.9) return null;
    for (let i = 1; i < usable.length; i++) if (usable[i].t - usable[i-1].t > 2) return null;
    return usable;
}

async function updateLiveEstimate() {
    if (!tripActive || estimateController || !navigator.onLine || telemetryStream.length < 50) return;
    const now = Date.now();
    if (now - lastEstimateRequestMs < 15000 || now - lastGpsFixMs > 5000) return;
    const usable = previewSamples();
    if (!usable) return;
    lastEstimateRequestMs = now;
    const sessionId = activeSessionId;
    const stride = Math.max(1, Math.ceil((usable.length-1)/5999));
    const samples = [];
    for (let i = 0; i < usable.length; i += stride) samples.push(usable[i]);
    if ((usable.length-1)%stride) samples.push(usable[usable.length-1]);
    const controller = new AbortController();
    estimateController = controller;
    try {
        const {response, data:result} = await AutoXAKSession.fetchJSON('/api/v1/telemetry/preview', {
            method:'POST', headers:{'Content-Type':'application/json', ...AutoXAKSession.getAuthHeaders()},
            body:JSON.stringify({session_id:sessionId,user_id:recordingOwnerId,car_id:recordingCarId,
                telemetry_stream:samples,sampling_stride:stride}), signal:controller.signal
        },8000);
        if (!response.ok) return;
        if (!tripActive || activeSessionId!==sessionId || result.session_id!==sessionId
            || result.status!=='PREVIEW') return;
        document.getElementById('trip-live-savings').innerText = Number.isFinite(result.cost_savings_rub) ? `${result.cost_savings_rub>=0?'+':''}${result.cost_savings_rub.toFixed(2)} ₽` : '—';
        document.getElementById('trip-live-smooth').textContent = Number.isFinite(result.smooth_score)?`${result.smooth_score}/100`:'—';
        document.getElementById('trip-live-savings').title = Number.isFinite(result.cost_savings_rub)?'Расчётная оценка относительно базового лихача':'Укажите городской расход в гараже и дождитесь данных датчиков.';
    } catch (_) {
        if (tripActive && activeSessionId===sessionId) document.getElementById('trip-live-savings').title = 'Обновление расчёта после восстановления связи.';
    } finally {
        if (estimateController===controller) estimateController=null;
    }
}
