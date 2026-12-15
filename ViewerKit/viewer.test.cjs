const { test } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright-core');

test('viewer calibration, orientation, dimensional round trips and illustrations', async t => {
    const resources = path.join(__dirname,'../IPA/Modules/3D creation/Viewer/Resources');
    const files = new Map([
        ['/test.obj','mtllib test.mtl\nv -1 -1 0\nv 1 -1 0\nv 1 1 0\nv -1 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nusemtl clay\nf 1/1 2/2 3/3\nf 1/1 3/3 4/4\n'],
        ['/test.mtl','newmtl clay\nKd 1 1 1\nmap_Kd texture.png\n'],
        ['/texture.png',Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jLn0AAAAASUVORK5CYII=','base64')]
    ]);
    const server = http.createServer((req,res) => {
        if (files.has(req.url)) return res.end(files.get(req.url));
        if (['/viewer.html','/viewer.js'].includes(req.url)) {
            res.setHeader('Content-Type',req.url.endsWith('js') ? 'text/javascript' : 'text/html');
            return res.end(fs.readFileSync(path.join(resources,req.url)));
        }
        res.statusCode = 404; res.end();
    });
    await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
    t.after(()=>server.close());
    const base = 'http://127.0.0.1:'+server.address().port;
    const browser = await chromium.launch({executablePath:process.env.CHROME_PATH || undefined,
        args:['--use-angle=swiftshader','--enable-unsafe-swiftshader']});
    t.after(()=>browser.close());
    const page = await browser.newPage();
    let lastSave, nativeState, decision = 'copy';
    const confirmations = [];
    await page.exposeFunction('viewerMessage',message=>{
        if (message.action === 'viewerState') nativeState = message.state;
        if (message.action === 'confirm') {
            confirmations.push(message.text);
            if (message.ext) return decision;
        }
        if (message.action === 'save') {
            lastSave = message;
            files.set('/saved.'+message.ext,Buffer.from(message.data,'base64'));
            for (const [name,value] of Object.entries(message.assets || {})) files.set('/'+name,Buffer.from(value,'base64'));
        }
        return true;
    });
    await page.addInitScript(()=>window.webkit={messageHandlers:{ipa:{postMessage:info=>window.viewerMessage(info)}}});
    await page.goto(base+'/viewer.html');
    const open = async name => {
        await page.evaluate(async url=>await window.ipaOpen(url,true),base+'/'+name);
        assert.equal(await page.locator('#status').textContent(),'Model loaded.');
    };
    const save = async ext => {
        await page.evaluate(ext=>window.ipaExport(ext),ext);
        assert.equal(await page.locator('#status').textContent(),'Model saved.');
        assert.equal(lastSave.ext,ext);
    };
    const bounds = () => {
        const verts = files.get('/saved.obj').toString().split('\n').filter(l=>l.startsWith('v ')).map(l=>l.split(' ').slice(1).map(Number));
        return [0,1,2].map(i=>Math.max(...verts.map(v=>v[i]))-Math.min(...verts.map(v=>v[i])));
    };
    for (const ext of ['obj','glb','gltf','ply','stl','usdz','3mf']) {
        await open('test.obj');
        await save(ext);
        await open('saved.'+ext);
        await save('obj');
        const dims = bounds();
        assert(dims.every((value,i)=>Math.abs(value-[2,2,0][i])<1e-4),ext+' dimensions '+dims);
        if (!['ply','stl'].includes(ext)) assert(Object.keys(lastSave.assets).some(k=>k.endsWith('.png')),ext+' diffuse texture');
    }

    await open('test.obj');
    assert.equal(await page.locator('#panel').isVisible(), true);
    await page.getByRole('button', {name:'Measure distance'}).click();
    assert.equal(await page.locator('#tool').inputValue(), 'Measure distance');
    assert.equal(await page.locator('#reference').isVisible(), false);
    await page.getByRole('button', {name:'Calibrate', exact:true}).click();
    assert.equal(await page.locator('#reference').isVisible(), true);
    assert.equal(await page.getByRole('button', {name:'Calibrate', exact:true}).getAttribute('aria-pressed'), 'true');
    const rect = await page.locator('canvas').boundingBox();
    const click = dx=>page.mouse.click(rect.x+rect.width/2+dx,rect.y+rect.height/2);
    await click(-15); await click(15);
    // Inspect the rendered canvas, not just the internal selection count.
    const screenshot = await page.locator('canvas').screenshot();
    const orangePixels = await page.evaluate(async bytes => {
        const image = new Image(); image.src = 'data:image/png;base64,' + bytes; await image.decode();
        const c = document.createElement('canvas'); c.width = image.width; c.height = image.height;
        const ctx = c.getContext('2d'); ctx.drawImage(image, 0, 0);
        const pixels = ctx.getImageData(0, 0, c.width, c.height).data;
        let count = 0;
        for (let i = 0; i < pixels.length; i += 4)
            if (pixels[i] > 230 && pixels[i+1] > 120 && pixels[i+1] < 200 && pixels[i+2] < 40) count++;
        return count;
    }, screenshot.toString('base64'));
    assert(orangePixels > 50, 'both measurement markers are visible on the model');
    assert.equal(await page.locator('#segment').isVisible(),true);
    await page.click('#back');
    assert.equal(await page.locator('#add').isDisabled(),true);
    await click(15);
    const mode = name=>page.getByRole('button',{name,exact:true}).click();
    await mode('Orbit camera');
    await mode('Calibrate');
    assert.equal(await page.locator('#add').isEnabled(), true, 'orbiting preserves selected points');
    const add = async cm=>{
        await page.fill('#length',String(cm));
        await page.press('#length','Enter');
    };
    await add('3.2,4');
    assert.equal(await page.locator('#refs li').count(),0);
    await add('5,25');
    assert.match(await page.textContent('#refs'),/5[.,]25 cm/);
    await page.click('#refs button:last-child');
    assert.equal(await page.locator('#apply').isDisabled(),true);
    for (const cm of [2,4]) {
        await click(-15); await click(15);
        await add(cm);
    }
    assert.match(await page.locator('#count').textContent(),/^2 /);
    assert.match(await page.textContent('#mean'), /Mean factor/);
    assert.match(await page.textContent('#spread'), /33[.,]33/);
    await page.click('#refs li:first-child button:first-child');
    assert.equal(await page.inputValue('#length'),'2');
    await add(2);
    assert.equal(await page.locator('#refs li').count(),2);
    await page.click('#apply');
    await mode('Measure distance');
    await click(-15); await click(15);
    assert.equal(await page.locator('#reading').textContent().then(s=>s.endsWith(' cm')),true);
    assert(confirmations.some(s=>s.includes('Replace automatic calibration')));
    assert.equal(await page.locator('#calibration').textContent(),'Calibrated · Manual');
    await save('obj'); assert(bounds()[0]>2);
    await page.click('#undo');
    assert.equal(await page.locator('#refs li').count(),2);
    assert.match(await page.textContent('#extents'), /2 × 2 × 0 cm/);
    await page.click('#redo');
    assert.equal(await page.locator('#refs li').count(),0);
    assert.equal(await page.textContent('#calibration'),'Calibrated · Manual');
    await page.click('#undo');
    decision = 'replace';
    await save('obj');
    assert.equal(lastSave.replace,true);
    decision = 'copy'; assert.equal(bounds()[0],2);
    await mode('Rotate model');
    await page.fill('#y','90'); await page.locator('#y').press('Tab');
    await save('obj'); assert(Math.abs(bounds()[2]-2)<1e-6);
    await page.getByRole('button', {name:'Rotate model'}).click();
    await page.mouse.move(rect.width/2,rect.height/2); await page.mouse.down();
    await page.mouse.move(rect.width/2+80,rect.height/2+30); await page.mouse.up();
    await save('obj'); assert(bounds()[0]>0.1);

    await open('test.obj');
    await save('obj');
    assert(Math.abs(bounds()[2]) < 1e-6);
    await page.evaluate(()=>document.querySelector('#illustrate').onclick());
    const originalFront = lastSave.data;
    await page.evaluate(()=>{ window.ipaNative = true; });
    const viewport = page.locator('#viewport');
    const box = await viewport.boundingBox();
    await page.mouse.move(box.x+box.width/2,box.y+box.height/2);
    await page.mouse.down({button:'right'});
    await page.mouse.move(box.x+box.width/2+45,box.y+box.height/2+20);
    await page.mouse.up({button:'right'});
    await viewport.dispatchEvent('wheel',{deltaY:-180});
    await page.addStyleTag({content:'#status {display:none}'});
    const beforeFront = await viewport.screenshot();
    await page.evaluate(()=>window.ipaControl('set-front',null,null));
    const afterFront = await viewport.screenshot();
    assert(beforeFront.equals(afterFront), 'setting front preserves the zoomed and panned view');
    assert.equal(nativeState.calibrated,true);
    assert.equal(nativeState.canUndo,true);
    assert(nativeState.revision > 0);
    await save('obj');
    assert(bounds()[2] > 0.1, 'setting front changes exported geometry');
    await page.evaluate(()=>document.querySelector('#illustrate').onclick());
    assert.notEqual(lastSave.data, originalFront, 'front illustration follows model orientation');
    await page.click('#undo');
    await save('obj');
    assert.equal(nativeState.revision,0);
    assert(Math.abs(bounds()[2]) < 1e-6, 'orientation can be undone');
    for (const mode of ['Orthographic view','Multiview plate','Cross section','Silhouette','Profile']) {
        await page.selectOption('#doc',mode);
        await page.evaluate(()=>document.querySelector('#illustrate').onclick());
        assert.equal(lastSave.ext,'png');
        const png = files.get('/saved.png');
        assert.equal(png.readUInt32BE(16),mode === 'Multiview plate' ? 4800 : 1200);
        assert.equal(png.readUInt32BE(20),mode === 'Multiview plate' ? 3600 : 1200);
        const cornerAlpha = await page.evaluate(async base64=>{
            const img = new Image(); img.src = 'data:image/png;base64,'+base64; await img.decode();
            const canvas = document.createElement('canvas'); canvas.width = img.width; canvas.height = img.height;
            const ctx = canvas.getContext('2d'); ctx.drawImage(img,0,0);
            return ctx.getImageData(img.width-1,img.height-1,1,1).data[3];
        },lastSave.data);
        assert.equal(cornerAlpha,0,mode+' transparent background');
        const barPixels = await page.evaluate(async base64=>{
            const img = new Image(); img.src = 'data:image/png;base64,'+base64; await img.decode();
            const canvas = document.createElement('canvas'); canvas.width = img.width; canvas.height = img.height;
            const ctx = canvas.getContext('2d'); ctx.drawImage(img,0,0);
            if (img.height === 3600) {
                for (const [x,y] of [[1,0],[0,1],[1,1],[2,1],[3,1],[1,2]]) {
                    if (ctx.getImageData(x*1200+32,y*1200+1167,1,1).data[3]) return -1;
                    if (!ctx.getImageData(x*1200+48,y*1200+47,300,28).data.some(v=>v)) return -2;
                }
                const row = ctx.getImageData(4200,3535,536,1).data;
                let width = 0;
                while (width < 536 && row[(535-width)*4+3]>0) width++;
                return width/2;
            }
            const row = ctx.getImageData(32,1167,300,1).data;
            let width = 0;
            while (width < 300 && row[width*4+3]>0 && row[width*4]<128) width++;
            return width;
        },lastSave.data);
        // A 0.5 cm bar with a square of side 2 cm in a 1.12-diagonal orthographic field.
        assert(Math.abs(barPixels-0.5*1200/(Math.sqrt(8)*1.12))<1,mode+' scale bar');
    }

    for (const direction of ['Front','Back','Right','Left','Top','Bottom']) {
        await page.selectOption('#direction',direction);
        await page.selectOption('#doc','Orthographic view');
        await page.evaluate(()=>document.querySelector('#illustrate').onclick());
        assert.equal(lastSave.ext,'png',direction+' illustration');
    }

    await page.selectOption('#resolution','2400');
    await page.selectOption('#doc','Orthographic view');
    await page.click('#preview');
    await page.waitForSelector('dialog[open]');
    assert.equal(await page.textContent('#dimensions'),'2400 × 2400 px');
    await page.click('#saveProof');
    await page.waitForSelector('dialog[open]',{state:'hidden'});
    assert.equal(files.get('/saved.png').readUInt32BE(16),2400);
    await page.evaluate(url=>window.ipaOpen(url,false),base+'/test.obj');
    assert.equal(await page.locator('#bar').isDisabled(),true);
    assert.equal(await page.textContent('#extents'),'');
    assert.equal(await page.locator('#redo').isDisabled(),true);
    await mode('Measure distance');
    await click(-15); await click(15);
    assert.doesNotMatch(await page.locator('#reading').textContent(),/cm/);
    await page.evaluate(url=>window.ipaOpen(url,false),base+'/missing.obj');
    assert.equal(await page.locator('#panel').isVisible(),true);
    await save('obj');
    assert.equal(bounds()[0],2);
    assert.equal(lastSave.replace,false);
    assert(confirmations.at(-1).includes('Scale unverified'));
    decision = false;
    lastSave = null;
    await page.evaluate(()=>window.ipaExport('obj'));
    assert.equal(lastSave,null);
    for (const width of [450,680,1100]) {
        await page.setViewportSize({width,height:650});
        await mode('Calibrate');
        assert.equal(await page.evaluate(()=>panel.scrollWidth <= panel.clientWidth),true);
        await page.click('#fit');
    }
});
