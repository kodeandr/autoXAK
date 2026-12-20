/* HUD formatting helpers. Pure text/formatting utilities shared by the
   trip HUD and the cockpit; they never touch recording state. */

// ==================== Trip formatting ====================

function haversineKm(lat1, lon1, lat2, lon2) {
    const toRad = (d) => (d * Math.PI) / 180.0;
    const R = 6371.0;
    const dLat = toRad(lat2 - lat1);
    const dLon = toRad(lon2 - lon1);
    const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
    return 2 * R * Math.atan2(Math.sqrt(a), Math.sqrt(Math.max(0, 1 - a)));
}

function formatCockpitSavings(val) {
    const num = Number(val);
    if (isNaN(num)) return "+0.0 ₽";
    const str = (Math.round(num * 100) % 10 === 0) ? num.toFixed(1) : num.toFixed(2);
    return `${num>=0?'+':''}${num===0?'0':str} ₽`;
}

function formatDistance(km) {
    const value=Math.max(0,Number(km)||0);
    return value>0 && value<1 ? `${Math.round(value*1000)} м` : `${value.toFixed(1).replace(/\.0$/,'')} км`;
}

function formatDurationHoursMins(totalSec) {
    const sec = Math.max(0, Number(totalSec) || 0);
    const hrs = Math.floor(sec / 3600);
    const mins = Math.floor((sec % 3600) / 60);
    return `${hrs} ч ${String(mins).padStart(2, '0')} мин`;
}

// ==================== Trip glow state ====================

function setTripGlowState(state) {
    const screen = document.getElementById('active-trip-screen');
    screen.classList.remove('glow-green', 'glow-yellow', 'glow-red');
    screen.classList.add(`glow-${state}`);
}
