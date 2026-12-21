/* Cockpit dashboard, geo prompts, trip summary and page bootstrap. */

// ==================== Car names and cockpit ====================

const CAR_NAMES_FALLBACK = {
    "haval_jolion_15t_4wd": "Haval Jolion 1.5T 4WD",
    "haval_jolion_15t_fwd": "Haval Jolion 1.5T 2WD",
    "haval_jolion_15t": "Haval Jolion 1.5T 4WD",
    "skoda_octavia_16mpi_mt": "Skoda Octavia 1.6 MPI",
    "skoda_octavia_14tsi_dsg": "Skoda Octavia 1.4 TSI",
    "skoda_octavia_14tsi": "Skoda Octavia 1.4 TSI",
    "skoda_octavia_20tsi_dsg_4wd": "Skoda Octavia 2.0 TSI 4x4",
    "geely_coolray_15t_fwd": "Geely Coolray 1.5T",
    "geely_coolray_15t": "Geely Coolray 1.5T",
    "lada_vesta_16_mt": "LADA Vesta NG 1.6",
    "lada_vesta_18_cvt": "LADA Vesta NG 1.8",
    "chery_tiggo_7pro_16t_awd": "Chery Tiggo 7 Pro Max"
};

async function resolveCarDisplayName(carId) {
    const savedName = localStorage.getItem('autoXAK_selected_car_name') || localStorage.getItem('autoXAK_car_name');
    if (savedName && savedName.trim().length > 0 && !savedName.includes('undefined')) {
        return savedName.trim();
    }
    try {
        const {response:res, data} = await AutoXAKSession.fetchJSON('/api/v1/vehicles/catalog');
        if (res.ok) {
            const items = Array.isArray(data) ? data : (data.catalog || []);
            for (const item of items) {
                if (item.id === carId) {
                    const cleanTitle = (item.full_name || `${item.make || ''} ${item.model || ''} ${item.trim || ''}`).replace(/\s*\([^)]*\)/g, '').trim();
                    return cleanTitle || item.id;
                }
            }
        }
    } catch (_) {}
    return CAR_NAMES_FALLBACK[carId] || "Мой автомобиль";
}

let cockpitSync = null;
function syncCockpitWithBackend() {
    if (!cockpitSync) cockpitSync=refreshCockpit().finally(()=>{cockpitSync=null;});
    return cockpitSync;
}
async function refreshCockpit() {
    const owner=AutoXAKSession.getUserId();
    if (!owner) return;
    await AutoXAKSession.syncPendingProfile();
    if (navigator.onLine && !document.getElementById('summary-modal').classList.contains('active')) {
        try {await AutoXAKOfflineStore.syncPendingTrips();} catch (_) {}
    }
    if (owner!==AutoXAKSession.getUserId()) return;
    currentUserId=owner;
    const headers=AutoXAKSession.getAuthHeaders();
    let cached={};
    try {
        const saved=JSON.parse(localStorage.getItem('autoXAK_dashboard_cache') || '{}');
        if (saved.user_id===owner) cached=saved;
    } catch (_) {}
    let totalRub=Number(cached.totalRub)||0, totalTrips=Number(cached.totalTrips)||0;
    let ghostStatus=cached.ghostStatus || 'базовый лихач', resolvedCarId=currentCarId;
    let confirmed=false;
    if (navigator.onLine) {
        const replies=await Promise.allSettled([
            AutoXAKSession.fetchJSON(`/api/v1/users/${encodeURIComponent(owner)}/dashboard`,{headers}),
            AutoXAKSession.fetchJSON(`/api/v1/users/${encodeURIComponent(owner)}/profile`,{headers})
        ]);
        if (owner!==AutoXAKSession.getUserId()) return;
        if (replies[0].status==='fulfilled' && replies[0].value.response.ok) {
            const dash=replies[0].value.data;
            totalRub=Number(dash.total_savings_rub)||0;
            totalTrips=Number(dash.total_trips)||0;
            resolvedCarId=dash.car_id || resolvedCarId;
            ghostStatus=dash.ghost_twin_status?.toLowerCase().includes('базовый') ? 'базовый лихач' : (dash.ghost_twin_status || ghostStatus);
            confirmed=true;
        }
        if (replies[1].status==='fulfilled' && replies[1].value.response.ok && !localStorage.getItem('autoXAK_pending_profile')) {
            const prof=replies[1].value.data;
            resolvedCarId=prof.car_id || resolvedCarId;
            currentCityFuelRate=Number.isFinite(prof.fuel_consumption)?prof.fuel_consumption:null;
            if(currentCityFuelRate!==null)localStorage.setItem("autoXAK_fuel_pass",String(currentCityFuelRate));
            if (prof.car_name) localStorage.setItem('autoXAK_selected_car_name',prof.car_name);
            else if (localStorage.getItem('autoXAK_selected_car_id')!==resolvedCarId) localStorage.removeItem('autoXAK_selected_car_name');
        }
    }
    try {
        const pending=JSON.parse(localStorage.getItem('autoXAK_pending_profile') || 'null');
        if (pending?.user_id===owner) resolvedCarId=pending.car_id || resolvedCarId;
    } catch (_) {}
    if (!tripActive && !finishingTrip) currentCarId=resolvedCarId;
    localStorage.setItem('autoXAK_selected_car_id',currentCarId);
    const carDisplayName=await resolveCarDisplayName(currentCarId);
    if (owner!==AutoXAKSession.getUserId()) return;
    if (confirmed) {
        try {localStorage.setItem('autoXAK_dashboard_cache',JSON.stringify({user_id:owner,totalRub,totalTrips,ghostStatus}));} catch (_) {}
    }
    document.getElementById('cockpit-car-name').innerText=carDisplayName;
    document.getElementById('cockpit-savings-val').innerText=formatCockpitSavings(totalRub);
    document.getElementById('cockpit-trips-count').innerText=String(totalTrips);
    document.getElementById('savings-empty-caption').hidden=totalTrips>0;
    AutoXAKProgress.refresh('cockpit-progress',7);
    document.getElementById('cockpit-ghost-status').innerText=ghostStatus;
}

function logoutAndGoLogin() {
    AutoXAKSession.clearSession();
    window.location.href = '/login';
}

// ==================== Geo prompts ====================

// ==================== ПРОВЕРКА ГЕОЛОКАЦИИ И ЗАПУСК ====================
function closeGeoModals() {
    document.getElementById('modal-geo-denied').classList.remove('active');
    document.getElementById('modal-geo-disabled').classList.remove('active');
}

function retryGeoPermission() {
    closeGeoModals();
    window.alert('Разрешите геолокацию для этого сайта в настройках браузера. Запись поездки продолжается.');
}

// ==================== Trip summary and experiment ====================

// ==================== ЗАВЕРШЕНИЕ И ОТКРЫТИЕ ЭКРАНА "ИТОГ ПОЕЗДКИ" ====================
let finishedResult=null, experimentSummaryVersion=0;
function showTripSummary(result, payload, pending, serverFailure=null) {
    experimentSummaryVersion++;
    experimentShareUrl='';
    document.getElementById('share-block').style.display='none';
    document.getElementById('share-copy-btn').textContent='Скопировать ссылку';
    const value=(id,n,format=String)=>{document.getElementById(id).textContent=Number.isFinite(n)?format(n):'—';};
    value('sum-savings-rub',result.cost_savings_rub,n=>`${n>=0?'+':''}${n.toFixed(2)} ₽`);
    value('sum-starts',result.harsh_accel_count);value('sum-brakes',result.harsh_brake_count);
    value('sum-bumps',result.road_anomalies_count);value('sum-idle',result.traffic_jam_seconds,n=>`${Math.round(n/60)} мин`);
    value('sum-distance',result.distance_km,formatDistance);value('sum-duration',result.duration_seconds,formatDurationHoursMins);
    value('sum-smooth',result.smooth_score,n=>`${n}/100`);
    document.querySelector('#summary-modal .trophy-text').textContent=
        serverFailure?'Не сохранено на сервере':pending?'Ожидает синхронизации':'Оценка сохранена';
    document.querySelector('#summary-modal .summary-sub-caption').textContent='Расчётная разница затрат на топливо относительно модельного сценария';
    // A rejected upload is a server answer, not an absent network: name the
    // status so the user (and support) see what actually happened.
    const banner=document.getElementById('sum-offline-banner');
    banner.textContent=serverFailure||'Поездка синхронизируется при появлении сети. Итог будет уточнён.';
    banner.classList.toggle('visible',pending||!!serverFailure);
    document.getElementById('summary-modal').classList.add('active');
    try {localStorage.setItem('autoXAK_unclaimed_summary',JSON.stringify({user_id:payload.user_id,session_id:result.session_id,result,pending,serverFailure}));} catch(_) {}
    if(!pending) experimentAfterSummary(result);
}

// ==================== ЭКСПЕРИМЕНТ: summary_viewed, «Поделиться», окно «Про» ====================
let experimentShareUrl='';
function experimentAfterSummary(result) {
    if(!window.AutoXAKSession || !AutoXAKSession.trackEvent) return;
    const sid=result&&result.session_id?String(result.session_id):null;
    const version=experimentSummaryVersion;
    // summary_viewed is sent once per synchronized trip.
    try {
        const key='autoxak_summary_viewed_'+sid;
        if(sid && !localStorage.getItem(key)){localStorage.setItem(key,'1');AutoXAKSession.trackEvent('summary_viewed',{trip_id:sid});}
    } catch(_) {}
    AutoXAKSession.getExperimentStatus().then(status=>{
        if(!status || version!==experimentSummaryVersion || !document.getElementById('summary-modal').classList.contains('active')) return;
        if(status.show_share){
            experimentShareUrl=status.share_url||'';
            document.getElementById('share-block').style.display=experimentShareUrl?'block':'none';
        }
        if(status.show_offer) openProOffer();
    }).catch(()=>{});
}
async function copyShareLink() {
    const button=document.getElementById('share-copy-btn');
    try {
        await navigator.clipboard.writeText(experimentShareUrl);
        button.textContent='Ссылка скопирована';
    } catch(_) {
        window.prompt('Скопируйте ссылку:',experimentShareUrl);
    }
}
function openProOffer() {
    const modal=document.getElementById('pro-modal');
    if(modal.classList.contains('active')) return;
    modal.classList.add('active');
    AutoXAKSession.trackEvent('pro_offer_shown');
}
function closeProOffer() {document.getElementById('pro-modal').classList.remove('active');}
async function submitProPreorder() {
    const error=document.getElementById('pro-error'),button=document.getElementById('pro-submit');
    const contact=document.getElementById('pro-contact').value.trim();
    const tariff=document.querySelector('input[name="pro-tariff"]:checked').value;
    error.textContent='';
    AutoXAKSession.trackEvent('pro_offer_clicked',{payload:{tariff}});
    if(!/^(@[A-Za-z0-9_]{5,32}|[^@\s]{1,64}@[^@\s]{1,128}\.[^@\s]{2,24})$/.test(contact)){
        error.textContent='Укажите Telegram в формате @username или email';return;
    }
    button.disabled=true;
    try {
        const {response}=await AutoXAKSession.fetchJSON('/api/v1/experiment/pro-preorder',{method:'POST',
            headers:{'Content-Type':'application/json',...AutoXAKSession.getAuthHeaders()},
            body:JSON.stringify({tariff,contact})});
        if(!response.ok) throw new Error('HTTP '+response.status);
        closeProOffer();
    } catch(_) {error.textContent='Не удалось сохранить заявку. Попробуйте позже.';}
    finally {button.disabled=false;}
}

// ==================== Offline history detail ====================

function saveTripDetailsLocally(sid, details, isOfflineTrip = false) {
    details = {...details, user_id: currentUserId};
    try {
        const map = JSON.parse(localStorage.getItem('autoXAK_trip_details_map') || '{}');
        map[sid] = details;
        localStorage.setItem('autoXAK_trip_details_map', JSON.stringify(map));

        if (isOfflineTrip) {
            const offList = JSON.parse(localStorage.getItem('autoXAK_offline_trips') || '[]');
            offList.unshift(details);
            localStorage.setItem('autoXAK_offline_trips', JSON.stringify(offList.slice(0, 50)));
        }
    } catch (_) {}
}

// ==================== Claiming ====================

let lastFinishedSessionId = null;

let claiming=false;
async function claimToPiggyBank() {
    if(claiming) return;
    claiming=true;
    const button=document.querySelector('#summary-modal .btn-lime-primary');button.disabled=true;
    try {
        localStorage.removeItem('autoXAK_unclaimed_summary');
        document.getElementById('summary-modal').classList.remove('active');
        await syncCockpitWithBackend();
    } catch(error) {window.alert(error.message);}
    finally {claiming=false;button.disabled=false;}
}

window.addEventListener('online', () => {
    syncCockpitWithBackend();
});

// ==================== Page bootstrap ====================

window.addEventListener('DOMContentLoaded', async () => {
    try {
    if (typeof AutoXAKSession !== 'undefined' && AutoXAKSession.ensureAuthenticated) {
        const session = await AutoXAKSession.ensureAuthenticated();
        if (session && session.userId) currentUserId = session.userId;
    }

    // Task 1: Active Trip Auto-Checkpointing & Reload Recovery
    // Check for unfinished active trip draft (phone call interruption recovery)
    try {
        const draft = await AutoXAKOfflineStore.getActiveTripDraft();
        if (draft && draft.session_id && draft.user_id === currentUserId) {
            const ageMs = Date.now() - Number(draft.created_at || 0);
            if (ageMs < 12 * 3600000) { // draft less than 12 hours old
                // Resume through the same start path as a fresh trip, so the
                // HUD clock, sensors and wake lock restart exactly once.
                try {
                    const session = await AutoXAKSession.ensureAuthenticated();
                    currentUserId = session.userId;
                } catch (_) {}
                await beginActiveTrip({
                    sessionId: draft.session_id,
                    ownerId: draft.user_id,
                    carId: draft.car_id || currentCarId,
                    startedAtMs: Number(draft.startWallTime || Date.now()),
                    elapsedMs: Number(draft.accumulatedActiveMs || 0),
                    stream: Array.isArray(draft.telemetry_stream) ? draft.telemetry_stream : [],
                    distanceKm: draft.distance_km,
                    bumpsCount: draft.bumpsCount,
                    harshAccelCount: draft.harshAccelCount,
                    harshBrakeCount: draft.harshBrakeCount
                });
            }
        }
    } catch (_) {}

    try {
        const summary=JSON.parse(localStorage.getItem('autoXAK_unclaimed_summary')||'null');
        if(summary?.user_id===currentUserId){finishedResult=summary.pending?null:summary.result;lastFinishedSessionId=summary.session_id;showTripSummary(summary.result,{user_id:currentUserId},summary.pending);}
    } catch(_){}
    await AutoXAKOfflineStore.recoverInterruptedTrips();
    await syncCockpitWithBackend();
    } catch(error) {console.warn('Session initialization:',error.message);}
});
