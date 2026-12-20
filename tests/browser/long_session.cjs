// Long recordings must keep the HUD clock honest and must never let a slow or
// hanging upload freeze the interface when the trip is finished.
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const base = process.env.AUTOXAK_BASE_URL || 'http://127.0.0.1:8000';

(async()=>{
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH || '/usr/bin/chromium', headless:true, args:['--no-sandbox']});
    try {
        const context = await browser.newContext();
        await context.addInitScript(()=>{
            window.__alerts=[];
            window.alert=message=>window.__alerts.push(message);
            // A fake clock and fake sensors: Date.now() only moves when the test
            // says so, which makes the HUD timer deterministic. Installed as an
            // init script so it survives the reload that exercises draft restore.
            // The fake clock survives the reload, otherwise draft timestamps
            // written before it would sit in the page's future.
            const saved=Number(sessionStorage.getItem('autoxak_test_clock'));
            let clock=saved||Date.now(),gps,meters=0;
            const sync=()=>sessionStorage.setItem('autoxak_test_clock',String(clock));
            Date.now=()=>clock;
            Object.defineProperty(DeviceMotionEvent,'requestPermission',{configurable:true,value:()=>Promise.resolve('granted')});
            Object.defineProperty(navigator,'geolocation',{configurable:true,value:{
                watchPosition:callback=>{gps=callback;return 0;},clearWatch:()=>{}
            }});
            window.__advance=ms=>{clock+=ms;sync();};
            window.__gps=(speed=10)=>{
                meters+=speed;
                gps({timestamp:clock,coords:{latitude:55.75+meters/111194.9266,longitude:37.61,accuracy:5,speed}});
            };
            window.__motion=count=>{
                for(let i=0;i<count;i++) {
                    clock+=20;sync();
                    const event=new Event('devicemotion');
                    Object.defineProperties(event,{acceleration:{value:{x:0.1,y:0,z:0}},
                        accelerationIncludingGravity:{value:{x:0.1,y:0,z:9.81}},
                        rotationRate:{value:{alpha:0,beta:0,gamma:0}},interval:{value:20}});
                    window.dispatchEvent(event);
                }
            };
            // Keep the real 1 Hz HUD tick reachable without waiting a real second.
            const originalInterval=window.setInterval;
            window.__hudTicks=[];
            window.setInterval=(callback,ms)=>{if(ms===1000) window.__hudTicks.push(callback);return originalInterval(callback,ms);};
        });
        const page = await context.newPage();
        const errors=[];
        page.on('pageerror',error=>errors.push(error.message));
        await page.goto(base+'/login');
        await page.click('.btn-guest');
        await page.waitForURL(base+'/');
        await page.waitForFunction(()=>window.AutoXAKSession && window.AutoXAKOfflineStore);

        await page.click('[onclick="requestStartTrip()"]');
        await page.waitForFunction(()=>tripActive);

        // Several thousand devicemotion samples, the shape of a real 20-minute ride.
        await page.evaluate(()=>{__gps(10);__motion(6000);});
        const samples=await page.evaluate(()=>({motion:motionSamples.length,stream:telemetryStream.length}));
        assert(samples.motion>=5900,samples.motion);
        assert.equal(samples.motion,samples.stream);
        // Sampling is capped at 50 Hz even though the device emits faster.
        const rate=await page.evaluate(()=>{
            const times=motionSamples.map(sample=>sample.timestamp_ms);
            const gaps=times.slice(1).map((time,index)=>time-times[index]);
            return Math.min(...gaps);
        });
        assert(rate>=19,`devicemotion sampling interval ${rate}ms`);

        // The timer follows the wall clock: a large jump shows up in full, which
        // a per-tick 50 ms accumulator could never produce.
        const expected=()=>page.evaluate(()=>{
            const seconds=Math.max(0,Math.floor((Date.now()-tripStartTime)/1000));
            return `${String(Math.floor(seconds/60)).padStart(2,'0')}:${String(seconds%60).padStart(2,'0')}`;
        });
        await page.evaluate(()=>{__advance(65000);});
        await page.evaluate(()=>{__hudTicks.forEach(tick=>tick());});
        assert.equal(await page.locator('#trip-timer-display').innerText(),await expected());
        await page.evaluate(()=>{__advance(600000);});
        await page.evaluate(()=>{__hudTicks.forEach(tick=>tick());});
        const lateTimer=await page.locator('#trip-timer-display').innerText();
        assert.equal(lateTimer,await expected());
        assert.equal(lateTimer,'13:05');

        // The hot path must not write to the DOM: a bump inside devicemotion is
        // only counted, and the HUD repaints it on the next tick.
        const domWrites=await page.evaluate(()=>{
            const node=document.getElementById('trip-live-bumps');
            let writes=0;
            const original=Object.getOwnPropertyDescriptor(HTMLElement.prototype,'innerText');
            Object.defineProperty(node,'innerText',{configurable:true,get(){return original.get.call(this);},set(value){writes++;original.set.call(this,value);}});
            __motion(200);
            return writes;
        });
        assert.equal(domWrites,0);

        // A hanging upload must not block the finish path: the local queue write
        // keeps the trip durable and the summary appears well inside the timeout.
        await page.route('**/api/v1/telemetry/session',()=>new Promise(()=>{}));
        const started=Date.now();
        await page.evaluate(()=>finishActiveTrip());
        const elapsed=Date.now()-started;
        assert(elapsed<12000,`finish took ${elapsed}ms`);
        assert.equal(await page.locator('#summary-modal').evaluate(element=>element.classList.contains('active')),true);
        assert.equal(await page.evaluate(()=>pendingFinishedPayload),null);
        assert.equal(await page.evaluate(()=>finishingTrip),false);
        assert.equal(await page.evaluate(()=>AutoXAKOfflineStore.countPendingTrips()),1);
        assert.deepEqual(await page.evaluate(()=>__alerts),[]);

        // All producers stop synchronously, before the network is even touched.
        const stopped=await page.evaluate(()=>({motion:!!motionHandler,timer:tripTimerInterval,
            checkpoint:draftCheckpointInterval,watch:geoWatchId,tripActive}));
        assert.deepEqual(stopped,{motion:false,timer:null,checkpoint:null,watch:null,tripActive:false});
        const frozen=await page.evaluate(()=>{
            const before=motionSamples.length;
            __motion(50);
            __gps();
            return motionSamples.length===before && telemetryStream.length===before;
        });
        assert.equal(frozen,true);

        await page.unroute('**/api/v1/telemetry/session');
        await page.evaluate(()=>claimToPiggyBank());
        await page.evaluate(()=>AutoXAKOfflineStore.syncPendingTrips());
        assert.equal(await page.evaluate(()=>AutoXAKOfflineStore.countPendingTrips()),0);

        // A trip that is only in the local queue is still uploaded in the
        // background, so a transient timeout costs no data.
        await page.route('**/api/v1/telemetry/session',route=>route.fulfill({status:503,contentType:'application/json',body:'{"detail":"unavailable"}'}));
        await page.click('[onclick="requestStartTrip()"]');
        await page.waitForFunction(()=>tripActive);
        await page.evaluate(()=>{__gps();__motion(200);});
        await page.evaluate(()=>finishActiveTrip());
        assert.equal(await page.locator('#summary-modal').evaluate(element=>element.classList.contains('active')),true);
        assert.equal(await page.evaluate(()=>AutoXAKOfflineStore.countPendingTrips()),1);
        await page.unroute('**/api/v1/telemetry/session');
        await page.evaluate(()=>AutoXAKOfflineStore.syncPendingTrips());
        assert.equal(await page.evaluate(()=>AutoXAKOfflineStore.countPendingTrips()),0);

        // Draft checkpoints never queue behind each other.
        const overlapped=await page.evaluate(async()=>{
            document.getElementById('summary-modal').classList.remove('active');
            await beginActiveTrip();
            // Let the checkpoint written by the start path settle first.
            await flushActiveDraft();
            let calls=0,release;
            const original=AutoXAKOfflineStore.saveActiveTripDraft;
            AutoXAKOfflineStore.saveActiveTripDraft=async draft=>{
                calls++;
                if(calls===1) await new Promise(resolve=>{release=resolve;});
                return original(draft);
            };
            const first=flushActiveDraft();
            flushActiveDraft();flushActiveDraft();flushActiveDraft();
            await new Promise(resolve=>setTimeout(resolve,50));
            release();
            await first;
            AutoXAKOfflineStore.saveActiveTripDraft=original;
            await finishActiveTrip();
            return calls;
        });
        assert.equal(overlapped,2,`checkpoint writes: ${overlapped}`);

        // A draft restored after the tab was killed must come back with its own
        // clock and counters, and with exactly one set of listeners.
        await page.evaluate(async()=>{
            const now=Date.now();
            await AutoXAKOfflineStore.saveActiveTripDraft({session_id:crypto.randomUUID(),user_id:AutoXAKSession.getUserId(),
                car_id:currentCarId,
                telemetry_stream:Array.from({length:120},(_,i)=>({t:i*0.02,ax:0,ay:0,az:9.81,gx:0,gy:0,gz:0,speed:0,lat:null,lon:null})),
                raw_recording:{started_at_ms:now-300000,ended_at_ms:now,end_reason:'interrupted',gps:[],motion:[]},
                startWallTime:now-300000,accumulatedActiveMs:300000,distance_km:1.2,smoothScore:100,
                harshAccelCount:3,harshBrakeCount:4,bumpsCount:2,lastSavingsRub:0,created_at:now});
        });
        await page.reload();
        await page.waitForFunction(()=>tripActive,{timeout:15000});
        const restored=await page.evaluate(()=>{
            __hudTicks.at(-1)();
            return {timer:document.getElementById('trip-timer-display').innerText,
                distance:document.getElementById('trip-live-distance').innerText,
                bumps:document.getElementById('trip-live-bumps').innerText,
                stream:telemetryStream.length,
                harsh:[liveHarshStarts,liveHarshBrakes]};
        });
        assert.deepEqual(restored,{timer:'05:00',distance:'1.2 км',bumps:'2',stream:120,harsh:[3,4]});
        const resumed=await page.evaluate(()=>{
            __gps();__motion(20);
            return {gps:gpsSamples.length,motion:motionSamples.length,stream:telemetryStream.length};
        });
        assert(resumed.gps===1 && resumed.motion>0 && resumed.stream>120,JSON.stringify(resumed));
        await page.evaluate(()=>finishActiveTrip());
        assert.equal(await page.evaluate(()=>finishingTrip),false);

        assert.deepEqual(errors,[]);
        console.log('Long session: wall-clock HUD timer, 50 Hz sampling cap, DOM-free hot path, instant finish with a hanging API, durable queue, background retry, non-overlapping checkpoints and draft restore passed');
        await context.close();
    } finally {await browser.close();}
})().catch(error=>{console.error(error);process.exit(1);});
