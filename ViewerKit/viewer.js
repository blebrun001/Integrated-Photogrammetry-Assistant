import * as T from 'three';
import {OrbitControls} from 'three/addons/controls/OrbitControls.js';
import {loadModel, exportModel} from './formats.js';
import {illustrate} from './illustration.js';

const el = id => document.getElementById(id);
const t = key => window.ipaStrings?.[key] ?? key;
for (const option of document.querySelectorAll('option')) option.value = option.value;
const walker = document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
while (walker.nextNode()) {
    const node = walker.currentNode, key = node.nodeValue.trim();
    if (key && node.parentElement.tagName !== 'SCRIPT') node.nodeValue = node.nodeValue.replace(key,t(key));
}
const status = text => { el('status').textContent = t(text); if (window.ipaNative) bridge({action:'viewerStatus', text:el('status').textContent}); };
const bridge = info => window.webkit.messageHandlers.ipa.postMessage(info);
const canvas = el('viewport');
const renderer = new T.WebGLRenderer({canvas,antialias:true});
renderer.setPixelRatio(Math.min(devicePixelRatio,2));
const scene = new T.Scene();
scene.background = new T.Color(0x383d43);
const camera = new T.PerspectiveCamera(38,1,0.01,10000);
const orbit = new OrbitControls(camera,canvas);
const ray = new T.Raycaster();
let dots = [];
function render() {
    // Keep markers legible at every zoom level, including after orbiting.
    for (const dot of dots) {
        const distance = camera.position.distanceTo(dot.position);
        const radius = 7 * 2 * distance * Math.tan(T.MathUtils.degToRad(camera.fov / 2)) / Math.max(canvas.clientHeight, 1);
        dot.scale.setScalar(radius);
    }
    renderer.render(scene,camera);
    const segment = el('segment');
    segment.toggleAttribute('hidden', dots.length !== 2);
    if (dots.length === 2) {
        dots.forEach((dot,i)=>{
            const point = dot.position.clone().project(camera);
            if (Math.abs(point.z)>1) segment.setAttribute('hidden','');
            segment.firstElementChild.setAttribute('x'+(i+1), (point.x+1)*canvas.clientWidth/2);
            segment.firstElementChild.setAttribute('y'+(i+1), (1-point.y)*canvas.clientHeight/2);
        });
    }
}
orbit.addEventListener('change',render);
const fill = new T.HemisphereLight(0xffffff,0xaaaab0,2.4);
const key = new T.DirectionalLight(0xffffff,2);
key.position.set(2,3,4);
const lighting = new T.Group();
lighting.add(fill,key);
scene.add(lighting);
const wire = new T.MeshBasicMaterial({wireframe:true,color:0xbcc6d0});
const solid = new T.MeshStandardMaterial({color:0xb3afa7,side:T.DoubleSide});
const overlay = new T.MeshBasicMaterial({wireframe:true,color:0x222222,transparent:true,opacity:0.45,depthWrite:false});
let model, loadID = 0, calibrated = '', references = [], picks = [], saved = [], drag;
let editing = null, busy = false, loading = false;
let revision = 0, persisted = 0, serial = 0, redo = [];
let dragFrame = 0;
const number = n => n.toLocaleString(undefined,{maximumSignificantDigits:6});
let materials = new Map(), lines = [];
const dotMaterial = new T.MeshBasicMaterial({color:0xffa900,depthTest:false,depthWrite:false});

function updateDimensions() {
    const box = new T.Box3().setFromObject(model,true);
    const size = box.getSize(new T.Vector3());
    el('extents').hidden = !calibrated;
    el('extents').textContent = calibrated ? 'X · Y · Z   '+size.toArray().map(number).join(' × ')+' cm' : '';
    return box;
}
function frame() {
    const box = updateDimensions();
    const size = Math.max(box.getSize(new T.Vector3()).length(),0.000001);
    const center = box.getCenter(new T.Vector3());
    if (!Number.isFinite(size) || box.isEmpty()) throw Error('The model contains no visible geometry.');
    orbit.target.copy(center);
    camera.near = size/10000; camera.far = size*1000;
    camera.position.copy(center).addScaledVector(new T.Vector3(1,0.7,1).normalize(),size*1.65/Math.min(1,camera.aspect));
    camera.updateProjectionMatrix(); orbit.update();
}
function style(mode) {
    for (const line of lines) line.removeFromParent();
    lines = [];
    for (const [mesh,mat] of materials) {
        mesh.material = mode === 'Solid' ? solid : mode === 'Wireframe' ? wire : mat;
        if (mode === 'Texture + wireframe') {
            const line = new T.Mesh(mesh.geometry,overlay);
            mesh.add(line); lines.push(line);
        }
    }
}
function placePoint(point) {
    picks.push(point.clone());
    const dot = new T.Mesh(new T.SphereGeometry(1,16,12),dotMaterial);
    dot.position.copy(point); dot.renderOrder = 1000; scene.add(dot); dots.push(dot);
}
function clearPicks() {
    editing = null;
    picks = [];
    for (const dot of dots) { dot.removeFromParent(); dot.geometry.dispose(); }
    dots = [];
    render();
}
function sync() {
    render();
    el('calibration').textContent = calibrated ? t('Calibrated')+' · '+t(calibrated) : t('Uncalibrated');
    el('bar').disabled = !calibrated;
    el('calibration').classList.toggle('active', !!calibrated);
    const mode = el('tool').value;
    el('reference').hidden = mode !== 'Calibrate';
    el('rotation').hidden = mode !== 'Rotate model';
    el('measurement').hidden = !['Calibrate','Measure distance'].includes(mode);
    el('back').disabled = !picks.length;
    canvas.style.cursor = el('measurement').hidden ? 'grab' : 'crosshair';
    el('reading').textContent = picks.length === 2 && calibrated
        ? number(picks[0].distanceTo(picks[1]))+' cm'
        : picks.length+' / 2' + (picks.length===2 ? ' · '+t('Uncalibrated') : '');
    for (const button of document.querySelectorAll('#modes button'))
        button.setAttribute('aria-pressed', String(button.dataset.mode === el('tool').value));
    orbit.enabled = el('tool').value === 'Orbit camera';
    el('count').textContent = references.length+' '+t('reference(s)');
    el('apply').disabled = !references.length;
    el('add').textContent = t(editing ? 'Update reference' : 'Add reference');
    el('add').disabled = picks.length !== 2;
    el('undo').disabled = !saved.length;
    el('redo').disabled = !redo.length;
    for (const axis of ['x','y','z']) el(axis).value = +(model.rotation[axis]*180/Math.PI).toFixed(3);
    if (window.ipaNative) bridge({action:'viewerState', state:{
        revision, calibration:el('calibration').textContent, extents:el('extents').textContent,
        reading:el('reading').textContent, hint:el('hint').textContent,
        canBack:!!picks.length, canAdd:picks.length===2, canApply:!!references.length,
        canUndo:!!saved.length, canRedo:!!redo.length, calibrated:!!calibrated,
        editing:!!editing, referenceLength:el('length').value, count:references.length, mean:el('mean').textContent,
        tool:el('tool').value, display:el('display').value, document:el('doc').value, direction:el('direction').value,
        slice:el('slice').value, scaleBar:el('bar').checked, resolution:el('resolution').value,
        spread:el('spread').textContent,
        references:references.map(ref=>number(ref.cm)+' cm · ×'+number(ref.factor)),
        x:el('x').value, y:el('y').value, z:el('z').value
    }});

}
function captureState(includeReferences) {
    return {lighting:lighting.quaternion.clone(),rotation:model.rotation.clone(),scale:model.scale.clone(),calibrated,revision,
        references:includeReferences ? references.map(ref=>({...ref})) : null};
}
function snapshot(includeReferences=false) {
    saved.push(captureState(includeReferences));
    if (saved.length>100) saved.shift();
    revision = ++serial;
    redo = [];
}
function restoreState(from,to) {
    if (!from.length || busy || loading || drag) return;
    const state = from.pop();
    to.push(captureState(state.references !== null));
    lighting.quaternion.copy(state.lighting);
    model.rotation.copy(state.rotation); model.scale.copy(state.scale);
    calibrated = state.calibrated;
    revision = state.revision;
    if (state.references) { references = state.references; listReferences(); }
    el('length').value = '';
    status(''); clearPicks(); frame(); sync();
}
function restoreDisplay(action) {
    style('Texture');
    return Promise.resolve().then(action).finally(()=>style(el('display').value));
}
for (const axis of ['x','y','z']) {
    const label = document.createElement('label');
    label.textContent = axis.toUpperCase()+' ';
    const input = document.createElement('input'); input.type = 'number'; input.id = axis; input.step = 'any';
    input.onchange = () => {
        if (!Number.isFinite(input.valueAsNumber)) return;
        snapshot(); model.rotation[axis] = input.valueAsNumber*Math.PI/180;
        clearPicks(); sync(); frame();
    };
    label.appendChild(input); el('axes').appendChild(label);
}
el('set-front').onclick = () => {
    if (!model || busy || loading || drag) return;
    snapshot();
    // Rotate the whole view around the model origin, preserving pan, distance and shading.
    const rotation = camera.getWorldQuaternion(new T.Quaternion()).invert();
    model.quaternion.premultiply(rotation);
    lighting.quaternion.premultiply(rotation);
    for (const point of [camera.position, orbit.target]) {
        point.sub(model.position).applyQuaternion(rotation).add(model.position);
    }
    orbit.update();
    clearPicks(); updateDimensions(); sync();
    status('Front orientation set. Export the model to save it.');
};
el('display').onchange = () => { style(el('display').value); render(); };
el('fit').onclick = () => { if (model) frame(); };
el('back').onclick = () => {
    if (!picks.length) return;
    picks.pop();
    const dot = dots.pop();
    dot.removeFromParent(); dot.geometry.dispose();
    status(''); sync();
};
function meanFactor() {
    return references.reduce((sum,ref)=>sum+ref.factor/references.length,0);
}
function listReferences() {
    el('mean').textContent = references.length > 1 ? t('Mean factor')+' ×'+number(meanFactor()) : '';
    const mean = meanFactor();
    const deviation = references.reduce((max,r)=>Math.max(max,Math.abs(r.factor/mean-1)),0);
    el('spread').textContent = references.length > 1
        ? t('Max. deviation from mean')+' '+deviation.toLocaleString(undefined,{style:'percent',maximumFractionDigits:2}) : '';
    el('refs').replaceChildren(...references.map(({cm,factor,points},i)=>{
        const row = document.createElement('li');
        const show = document.createElement('button');
        show.textContent = number(cm)+' cm · ×'+number(factor);
        show.title = t('Show reference');
        show.onclick = () => {
            clearPicks();
            for (const point of points) placePoint(model.localToWorld(point.clone()));
            editing = references[i];
            el('length').value = cm;
            sync();
        };
        const remove = document.createElement('button');
        remove.textContent = '×';
        remove.setAttribute('aria-label',t('Remove reference')+' '+(i+1));
        remove.onclick = () => {
            if (editing === references[i]) { clearPicks(); el('length').value = ''; }
            redo = []; references.splice(i,1); listReferences(); sync();
        };
        row.append(show,remove);
        return row;
    }));
}
el('tool').onchange = () => {
    if (el('tool').value === 'Rotate model') clearPicks();
    sync();
    el('hint').textContent = t({'Measure distance':'Click two surface points.',Calibrate:'Click two points, then add their known distance.', 'Rotate model':'Drag to rotate the model.'}[el('tool').value] || '');
    if (window.ipaNative) sync();
};
for (const button of document.querySelectorAll('#modes button')) button.onclick = () => {
    el('tool').value = button.dataset.mode;
    el('tool').onchange();
};
el('doc').onchange = () => el('sliceLabel').hidden = el('doc').value !== 'Cross section';
el('length').onkeydown = event => {
    if (event.key === 'Enter') el('add').click();
};
window.ipaOpen = async (url, automatic) => {
    if (busy) return t('Export in progress.');
    if (el('proof').open) el('proof').close();
    if ((revision !== persisted || references.length) && !await bridge({action:'confirm',text:t('Discard unsaved edits and references?')})) return false;
    const token = ++loadID;
    loading = true;
    status('Loading model…'); el('panel').inert = true;
    try {
        const loaded = await loadModel(url);
        if (token !== loadID) return false;
        const candidate = new T.Group();
        candidate.add(loaded.root);
        const next = new Map();
        candidate.traverse(mesh=>{ if (mesh.isMesh) next.set(mesh,mesh.material); });
        if (!next.size) throw Error(t('No mesh found in the model.'));
        const bounds = new T.Box3().setFromObject(candidate,true);
        if (bounds.isEmpty() || !Number.isFinite(bounds.getSize(new T.Vector3()).length()))
            throw Error(t('The model contains no visible geometry.'));
        style('Texture');
        if (model) {
            model.removeFromParent();
            model.traverse(mesh=>{
                mesh.geometry?.dispose();
                for (const mat of [].concat(mesh.material || [])) {
                    for (const value of Object.values(mat)) if (value?.isTexture) value.dispose();
                    mat.dispose();
                }
            });
        }
        lighting.quaternion.identity();
        model = candidate;
        materials = next;
        persisted = revision = serial = 0; redo = []; drag = null;
        el('length').value = '';
        el('panel').hidden = false; el('fit').hidden = false;
        resize();
        scene.add(model);
        clearPicks(); references = []; listReferences(); saved = []; calibrated = automatic ? 'Auto Scale' : ''; frame();
        el('tool').value = 'Orbit camera'; el('tool').onchange();
        style(el('display').value); el('panel').hidden = false; render();
        status(loaded.missing.length ? 'Missing model resources: '+loaded.missing.join(', ') : 'Model loaded.');
        return true;
    } catch (error) {
        if (token === loadID) status(error.message);
        return error.message;
    } finally {
        if (token === loadID) { loading = false; el('panel').inert = false; }
    }
};
canvas.addEventListener('pointerdown', e=>{
    if (loading || busy || e.button !== 0 || !model || el('tool').value === 'Orbit camera') return;
    if (el('tool').value === 'Rotate model') {
        drag = {x:e.clientX,y:e.clientY,moved:false}; canvas.setPointerCapture(e.pointerId); return;
    }
    const r = canvas.getBoundingClientRect();
    ray.setFromCamera(new T.Vector2((e.clientX-r.left)/r.width*2-1,1-(e.clientY-r.top)/r.height*2),camera);
    const hit = ray.intersectObjects([...materials.keys()],false)[0];
    if (!hit) return status('Click on the model surface.');
    status('');
    if (picks.length === 2) clearPicks();
    placePoint(hit.point);
    if (picks.length === 2 && el('tool').value === 'Calibrate') {
        el('length').focus(); el('length').select();
    }
    sync();
});
canvas.addEventListener('pointermove', e=>{
    if (!drag || busy || loading) return;
    const dx = e.clientX-drag.x, dy = e.clientY-drag.y;
    if (!dx && !dy) return;
    if (!drag.moved) { snapshot(); drag.moved = true; el('extents').hidden = true; }
    model.rotateOnWorldAxis(new T.Vector3(0,1,0),dx/120);
    model.rotateOnWorldAxis(new T.Vector3(1,0,0),dy/120);
    drag.x = e.clientX; drag.y = e.clientY;
    if (!dragFrame) dragFrame = requestAnimationFrame(()=>{ dragFrame = 0; sync(); });
});
canvas.addEventListener('lostpointercapture',()=>{
    if (drag?.moved) { updateDimensions(); sync(); }
    drag = null;
});
// Centre zoom remains available while picking, without changing the active tool.
canvas.addEventListener('wheel', e=>{
    if (!model || orbit.enabled || loading || busy || drag) return;
    e.preventDefault();
    const delta = e.deltaY * (e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? canvas.clientHeight : 1);
    const offset = camera.position.clone().sub(orbit.target);
    const distance = T.MathUtils.clamp(offset.length()*Math.exp(T.MathUtils.clamp(delta*0.0015,-1,1)),camera.near*8,camera.far/4);
    camera.position.copy(orbit.target).add(offset.setLength(distance));
    orbit.update(); render();
},{passive:false});
el('add').onclick = () => {
    if (picks.length !== 2) return;
    const raw = el('length').value.trim().replace(',','.');
    const cm = /^(?:[0-9]+(?:[.][0-9]*)?|[.][0-9]+)$/.test(raw) ? Number(raw) : NaN;
    const measured = picks[0].distanceTo(picks[1]);
    if (!(cm>0 && measured>0 && Number.isFinite(cm/measured))) return status('Enter a positive distance and choose distinct points.');
    const reference = {cm,factor:cm/measured,points:picks.map(p=>model.worldToLocal(p.clone()))};
    redo = [];
    if (editing) Object.assign(editing,reference);
    else references.push(reference);
    el('length').value = ''; status(''); clearPicks(); listReferences(); sync();
};
el('apply').onclick = async () => {
    if (!references.length) return;
    if (calibrated === 'Auto Scale' && !await bridge({action:'confirm',text:t('Replace automatic calibration with these manual references?')})) return;
    const next = model.scale.x * meanFactor();
    if (!(next>0 && Number.isFinite(next) && Number.isFinite(next/model.scale.x)))
        return status('Enter a positive distance and choose distinct points.');
    snapshot(true);
    model.scale.setScalar(next);
    references = []; listReferences(); calibrated = 'Manual'; clearPicks(); sync(); frame(); status('Manual calibration applied.');
};
el('undo').onclick = () => restoreState(saved,redo);
el('redo').onclick = () => restoreState(redo,saved);
document.addEventListener('keydown', event=>{
    if (!model || loading || busy || el('proof').open || event.target.matches('input,select,textarea')) return;
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'z') {
        event.preventDefault();
        el(event.shiftKey?'redo':'undo').click();
    } else if (event.key === 'Escape' && picks.length) {
        clearPicks(); status(''); sync();
    }
});
const warnings = {
    obj:'OBJ stores unitless coordinates. IPA writes centimetres, MTL and available diffuse, alpha and normal maps. PBR properties and hierarchy may change.',
    ply:'PLY stores numeric coordinates in centimetres. Image textures, material assignments and hierarchy will be lost.',
    stl:'STL stores only triangles and normals. IPA writes unitless coordinates in centimetres. Set the receiving unit accordingly.',
    '3mf':'3MF stores this mesh in centimetres. Components are flattened. Base colors and diffuse textures are retained; other material properties may change.',
    glb:'glTF uses metres. Materials are converted to glTF PBR. Unsupported shader properties may change.',
    gltf:'glTF uses metres. Materials are converted to glTF PBR. Unsupported shader properties may change.',
    usdz:'USDZ uses metres. Materials are converted to USD Preview Surface. Unsupported shader properties may change.'
};
window.ipaExport = async (ext) => {
    if (busy || loading || !model || !Object.hasOwn(warnings, ext)) return;
    busy = true; el('panel').inert = true;
    try {
        const text = t(warnings[ext]) + (calibrated ? '' : ' '+t('Scale unverified. Check the units before using this file for measurements.'));
        const choice = await bridge({action:'confirm',ext,text});
        if (!choice) return;
        status('Exporting…');
        await new Promise(resolve=>setTimeout(resolve,16));
        const {data, assets} = await restoreDisplay(()=>exportModel(model,ext));
        const base64 = await new Promise((resolve,reject)=>{
            const reader = new FileReader(); reader.onload = ()=>resolve(reader.result.split(',')[1]);
            reader.onerror = reject; reader.readAsDataURL(new Blob([data]));
        });
        if (await bridge({action:'save',ext,replace:choice==='replace',data:base64,assets:assets||{}})) { persisted = revision; status('Model saved.'); } else status('');
    } catch (error) { status(String(error)); }
    finally { busy = false; el('panel').inert = false; }
};
async function savePNG(data) {
    if (await bridge({action:'save',ext:'png',data})) status('Illustration saved.');
}
async function documentImage(preview) {
    if (busy || loading || !model) return;
    busy = true; el('panel').inert = true;
    try {
        const data = await restoreDisplay(()=>illustrate(model,el('doc').value,el('direction').value,
            +el('slice').value/100,calibrated && el('bar').checked,+el('resolution').value));
        if (!data) throw Error(t('Export PNG…'));
        if (preview) {
            const img = el('proofImage');
            img.alt = t(el('doc').value);
            img.src = 'data:image/png;base64,'+data;
            await img.decode();
            el('dimensions').textContent = img.naturalWidth+' × '+img.naturalHeight+' px';
            el('proof').showModal();
        } else await savePNG(data);
    } catch (error) { status(String(error)); }
    finally { busy = false; el('panel').inert = false; }
}
el('preview').onclick = () => documentImage(true);
el('illustrate').onclick = () => documentImage(false);
el('closeProof').onclick = () => el('proof').close();
el('proof').onclose = () => el('proofImage').removeAttribute('src');
el('saveProof').onclick = async () => {
    if (busy) return;
    busy = true;
    try { await savePNG(el('proofImage').src.split(',')[1]); }
    catch (error) { status(String(error)); }
    finally { busy = false; el('proof').close(); }
};
function resize() {
    const {width,height} = canvas.getBoundingClientRect();
    if (!width || !height) return;
    renderer.setSize(width,height,false); camera.aspect = width/height; camera.updateProjectionMatrix(); render();
}
new ResizeObserver(resize).observe(canvas);

bridge({action:'ready'});

// Native controls invoke the same actions as the browser controls.
window.ipaControl = async (id, value, index) => {
    if (busy || loading || !model) return;
    if (id === 'add-reference') { el('length').value = String(value); el('add').click(); return; }
    if (id === 'reference-show' || id === 'reference-remove') {
        el('refs').children[index]?.children[id === 'reference-show' ? 0 : 1]?.click();
        return;
    }
    const node = el(id);
    if (!node) return;
    if (value !== null && value !== undefined) {
        if (node.type === 'checkbox') node.checked = value;
        else node.value = String(value);
        if (id !== 'length' && id !== 'slice' && id !== 'bar' && id !== 'resolution') node.dispatchEvent(new Event('change'));
        if (window.ipaNative) sync();
    } else if (node.onclick) await node.onclick();
};
