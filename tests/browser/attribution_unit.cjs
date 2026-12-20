'use strict';

// No browser, server, database or third-party dependencies are needed for these regressions.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const staticDir = path.resolve(__dirname, '../../static');
const sessionSource = fs.readFileSync(path.join(staticDir, 'session.js'), 'utf8');
const loginSource = fs.readFileSync(path.join(staticDir, 'login.html'), 'utf8');
const indexSource = fs.readFileSync(path.join(staticDir, 'index.html'), 'utf8');
// index.html keeps the markup; the behaviour lives in the static/js/ modules.
const moduleSource = name => fs.readFileSync(path.join(staticDir, 'js', name), 'utf8');
const dashboardSource = moduleSource('dashboard.js');
const indexScript = fs.readdirSync(path.join(staticDir, 'js'))
    .filter(name => name.endsWith('.js'))
    .map(moduleSource)
    .join(String.fromCharCode(10));
const settle = () => new Promise(resolve => setImmediate(resolve));

function token(userId) {
    return 'header.' + Buffer.from(JSON.stringify({sub: userId, exp: 4102444800})).toString('base64url') + '.signature';
}
function storage(values = new Map()) {
    return {getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, String(value)),
        removeItem: key => values.delete(key), values};
}
function response(data = {}, status = 200) {
    return {ok: status >= 200 && status < 300, status, json: async () => data, headers: {get: () => null}};
}
function harness(search = '', saved = storage(), override) {
    const calls = [], redirects = [];
    const context = {
        localStorage: saved, URLSearchParams, URL, AbortController, setTimeout, clearTimeout, console,
        crypto: {randomUUID: () => '01234567-89ab-cdef-0123-456789abcdef'},
        atob: input => Buffer.from(input, 'base64').toString('binary'), navigator: {onLine: true},
        document: {readyState: 'loading'}, addEventListener() {},
        location: {search, assign: url => redirects.push(url), replace: url => redirects.push(url)},
        fetch: async (url, options = {}) => {
            const call = {url, ...options, body: options.body ? JSON.parse(options.body) : null};
            calls.push(call);
            if (override) {
                const result = await override(call);
                if (result) return result;
            }
            if (url === '/api/v1/auth/guest') return response({token: token('guest_test'), user_id: 'guest_test', is_guest: true});
            if (url === '/api/v1/auth/register') return response({token: token('guest_test'), user_id: 'guest_test', is_guest: false});
            if (url === '/api/v1/auth/me') return response({token: token(saved.getItem('autoXAK_user_id')), user_id: saved.getItem('autoXAK_user_id')});
            return response();
        }
    };
    context.window = context;
    vm.createContext(context);
    vm.runInContext(sessionSource, context, {filename: 'session.js'});
    return {context, calls, redirects, saved, session: context.AutoXAKSession};
}
function node() {
    const classes = new Set();
    return {hidden: false, value: '', textContent: '', style: {}, listeners: {},
        classList: {add: name => classes.add(name), remove: name => classes.delete(name), contains: name => classes.has(name),
            toggle(name, enabled) {if (enabled) classes.add(name); else classes.delete(name);}},
        addEventListener(event, callback) {this.listeners[event] = callback;}, setAttribute() {}, removeAttribute() {}};
}

for (const ref of ['c1_launch', 'r_abc123', 'cold_launch']) {
    test(`first touch ${ref} and sticky internal flag survive root/login/guest/event flow`, async () => {
        const first = harness('?ref=' + ref + '&internal_test=1');
        await settle();
        assert.equal(first.calls[0].body.initial_ref, ref);
        assert.equal(first.calls[0].body.internal_test, true);
        await assert.rejects(first.session.ensureAuthenticated(), /Выберите способ входа/);
        assert.deepEqual(first.redirects, ['/login']);
        const login = harness('', first.saved);
        await login.session.ensureAuthenticated({newGuest: true});
        const guest = login.calls.find(call => call.url.endsWith('/guest'));
        assert.equal(guest.body.ref, ref);
        assert.equal(guest.body.internal_test, true);
        assert.match(guest.body.browser_session_id, /^b_[a-z0-9]+$/);
        await login.session.trackEvent('summary_viewed', {trip_id: 'trip_1', initial_ref: 'cold_override', internal_test: false});
        const summary = login.calls.find(call => call.body?.event_type === 'summary_viewed');
        assert.equal(summary.body.initial_ref, ref);
        assert.equal(summary.body.internal_test, true);
        assert.equal(summary.headers.Authorization, 'Bearer ' + token('guest_test'));
        const later = harness('?ref=cold_other&internal_test=0', first.saved);
        await later.session.trackEvent('pro_offer_shown');
        assert.equal(later.session.initialRef(), ref);
        assert.equal(later.calls.at(-1).body.internal_test, true);
        later.session.clearSession();
        assert.equal(first.saved.getItem('autoxak_internal_test'), '1');
    });
}

test('invalid ref is ignored and whitespace normalization matches the backend', async () => {
    const invalid = harness('?ref=%3Cscript%3E');
    assert.equal(invalid.session.initialRef(), '');
    const valid = harness('?ref=%20c1_trimmed%20', invalid.saved);
    assert.equal(valid.session.initialRef(), 'c1_trimmed');
    await settle();
});

test('page visit is acknowledged only after success and retried after failures', async () => {
    const saved = storage();
    harness('', saved, async () => {throw new Error('offline');});
    await settle();
    assert.equal(saved.getItem('autoxak_page_visit_sent'), null);
    harness('', saved, async () => response({}, 503));
    await settle();
    assert.equal(saved.getItem('autoxak_page_visit_sent'), null);
    const accepted = harness('', saved);
    await settle();
    assert.equal(saved.getItem('autoxak_page_visit_sent'), 'anonymous');
    await accepted.session.ensureAuthenticated({newGuest: true});
    await settle();
    assert.equal(saved.getItem('autoxak_page_visit_sent'), 'guest_test');
    const authenticatedVisit = accepted.calls.find(call => call.body?.event_type === 'page_visit' && call.headers.Authorization);
    assert.ok(authenticatedVisit);
});

test('direct registration bootstraps a guest and includes proof before upgrading', async () => {
    const env = harness('?ref=cold_register&internal_test=1');
    const nodes = new Map();
    env.context.document.getElementById = id => {
        if (!nodes.has(id)) nodes.set(id, node());
        return nodes.get(id);
    };
    env.context.AutoXAKOfflineStore = {reassignOwner: async () => {}};
    const inline = [...loginSource.matchAll(/<script>([\s\S]*?)<\/script>/g)].at(-1)[1];
    vm.runInContext(inline, env.context, {filename: 'login-inline.js'});
    env.context.showAuthForm('register');
    assert.equal(nodes.get('register-privacy-notice').hidden, false);
    env.context.document.getElementById('auth-login').value = 'Tester';
    env.context.document.getElementById('auth-password').value = 'Abc!12345';
    await nodes.get('credentials-form').listeners.submit({preventDefault() {}});
    const guestIndex = env.calls.findIndex(call => call.url.endsWith('/guest'));
    const registerIndex = env.calls.findIndex(call => call.url.endsWith('/register'));
    assert.ok(guestIndex >= 0 && registerIndex > guestIndex);
    assert.equal(env.calls[guestIndex].body.ref, 'cold_register');
    assert.equal(env.calls[guestIndex].body.internal_test, true);
    assert.equal(env.calls[registerIndex].body.guest_id, 'guest_test');
    assert.equal(env.calls[registerIndex].headers.Authorization, 'Bearer ' + token('guest_test'));
    assert.equal(env.session.isGuest(), false);
    assert.deepEqual(env.redirects, ['/']);
    env.context.showAuthForm('login');
    assert.equal(nodes.get('register-privacy-notice').hidden, true);
});

test('guest and register privacy notices are informational, not blocking consent controls', () => {
    for (const id of ['guest-privacy-notice', 'register-privacy-notice']) {
        const notice = loginSource.match(new RegExp('<p id="' + id + '"[^>]*>([^<]+)</p>'));
        assert.ok(notice && notice[1].includes('152-ФЗ'));
    }
    assert.doesNotMatch(loginSource, /type=["']checkbox["']/);
    assert.match(loginSource, /class="btn-guest" onclick="handleContinueAsGuest\(\)"/);
    assert.match(loginSource, /id="credentials-form"/);
    assert.match(indexSource, /299 ₽\/мес\./);
    assert.match(indexSource, /2 490 ₽\/год/);
    assert.doesNotMatch(indexSource, /199\s*₽/);
    assert.match(indexSource + indexScript, /Расчётная разница затрат на топливо/);
});

test('stale status cannot expose sharing or reopen an offer on another or closed summary', async () => {
    const nodes = new Map();
    const get = id => {if (!nodes.has(id)) nodes.set(id, node()); return nodes.get(id);};
    const statusReplies = [], copied = [], events = [];
    const context = {
        localStorage: storage(), navigator: {clipboard: {writeText: async text => copied.push(text)}},
        formatDistance: String, formatDurationHoursMins: String,
        document: {getElementById: get, querySelector: selector => get(selector)},
        AutoXAKSession: {trackEvent: (...args) => {events.push(args); return Promise.resolve();},
            getExperimentStatus: () => new Promise(resolve => statusReplies.push(resolve))}
    };
    context.window = context;
    vm.createContext(context);
    const start = dashboardSource.indexOf('let finishedResult=null');
    const end = dashboardSource.indexOf('// ==================== Offline history detail');
    assert.ok(start > 0 && end > start);
    vm.runInContext(dashboardSource.slice(start, end), context, {filename: 'summary-inline.js'});
    const result = {session_id: 'trip_online', cost_savings_rub: 12};
    context.showTripSummary(result, {user_id: 'guest_test'}, false);
    context.showTripSummary({session_id: 'trip_pending'}, {user_id: 'guest_test'}, true);
    statusReplies.shift()({show_share: true, share_url: 'https://autoxak.ru/?ref=r_old', show_offer: true});
    await settle();
    assert.equal(get('share-block').style.display, 'none');
    assert.equal(get('pro-modal').classList.contains('active'), false);
    context.showTripSummary(result, {user_id: 'guest_test'}, false);
    statusReplies.shift()({show_share: true, share_url: 'https://autoxak.ru/?ref=r_abc123', show_offer: false});
    await settle();
    assert.equal(get('share-block').style.display, 'block');
    await context.copyShareLink();
    assert.deepEqual(copied, ['https://autoxak.ru/?ref=r_abc123']);
    assert.equal(events.filter(([type]) => type === 'summary_viewed').length, 1);
    context.showTripSummary(result, {user_id: 'guest_test'}, false);
    get('summary-modal').classList.remove('active');
    statusReplies.shift()({show_share: true, share_url: 'https://autoxak.ru/?ref=r_abc123', show_offer: true});
    await settle();
    assert.equal(get('pro-modal').classList.contains('active'), false);
});
