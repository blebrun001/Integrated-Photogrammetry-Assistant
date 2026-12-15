import * as T from 'three';
import {eachTriangle} from './formats.js';

const directions = {Front:[0,0,1], Right:[1,0,0], Left:[-1,0,0], Back:[0,0,-1], Top:[0,1,0], Bottom:[0,-1,0]};
// First-angle projection: opposite views are placed across from their viewing side.
const plate = [['Bottom',1,0], ['Right',0,1], ['Front',1,1], ['Left',2,1], ['Back',3,1], ['Top',1,2]];
export function illustrate(root, mode, direction, fraction, calibrated, width = 1200) {
    const multi = mode === 'Multiview plate';
    const views = multi ? plate : [[direction,0,0]];
    const height = width, ratio = width/1200;
    const sheet = document.createElement('canvas');
    sheet.width = width * (multi ? 4 : 1);
    sheet.height = height * (multi ? 3 : 1);
    const ctx = sheet.getContext('2d');
    const box = new T.Box3().setFromObject(root,true);
    const center = box.getCenter(new T.Vector3());
    const span = box.getSize(new T.Vector3()).length() * 1.12;
    const renderer = new T.WebGLRenderer({antialias:true,alpha:true,preserveDrawingBuffer:true});
    renderer.setSize(width,height,false);
    const scene = new T.Scene();
    const copy = root.clone();
    scene.add(copy,new T.HemisphereLight(0xffffff,0x888888,2));
    const light = new T.DirectionalLight(0xffffff,2);
    light.position.set(2,4,3); scene.add(light);
    const ink = new T.MeshBasicMaterial({color:0x171717,side:T.DoubleSide});
    if (mode === 'Silhouette' || mode === 'Profile') scene.overrideMaterial = ink;
    try {
        views.forEach(([view,column,row]) => {
            const axis = new T.Vector3(...directions[view]);
            const camera = new T.OrthographicCamera(-span/2,span/2,span/2,-span/2,span*0.001,span*5);
            camera.position.copy(center).addScaledVector(axis,span*2);
            if (view === 'Top') camera.up.set(0,0,-1);
            if (view === 'Bottom') camera.up.set(0,0,1);
            camera.lookAt(center); camera.updateMatrixWorld();
            ctx.save(); ctx.translate(column*width,row*height);
            if (mode === 'Cross section') {
                const plane = axis.dot(box.min)+(axis.dot(box.max)-axis.dot(box.min))*fraction;
                ctx.strokeStyle = '#151515'; ctx.lineWidth = 1.5*ratio; ctx.beginPath();
                eachTriangle(root,(a,b,c) => {
                    const hits = [];
                    for (const [p,q] of [[a,b],[b,c],[c,a]]) {
                        const d = axis.dot(p)-plane, e = axis.dot(q)-plane;
                        if ((d<0) !== (e<0)) hits.push(p.clone().lerp(q,d/(d-e)).project(camera));
                    }
                    if (hits.length === 2) {
                        ctx.moveTo((hits[0].x+1)*width/2,(1-hits[0].y)*height/2);
                        ctx.lineTo((hits[1].x+1)*width/2,(1-hits[1].y)*height/2);
                    }
                });
                ctx.stroke();
            } else {
                renderer.render(scene,camera);
                ctx.drawImage(renderer.domElement,0,0);
                if (mode === 'Profile') {
                    const pixels = ctx.getImageData(column*width,row*height,width,height);
                    const input = new Uint8ClampedArray(pixels.data);
                    for (let y=1;y<height-1;y++) for (let x=1;x<width-1;x++) {
                        const i = 4*(y*width+x);
                        const edge = input[i+3] > 0 && [4,-4,4*width,-4*width].some(offset=>input[i+offset+3] === 0);
                        pixels.data[i] = pixels.data[i+1] = pixels.data[i+2] = edge ? 20 : 0;
                        pixels.data[i+3] = edge ? 255 : 0;
                    }
                    ctx.putImageData(pixels,column*width,row*height);
                }
            }
            const labelScale = ratio * (multi ? 2 : 1);
            ctx.scale(labelScale,labelScale);
            ctx.fillStyle = '#161616'; ctx.font = '24px sans-serif';
            ctx.fillText(window.ipaStrings?.[view] ?? view,24,36);
            ctx.restore();
        });
        if (calibrated) {
            const base = 10**Math.floor(Math.log10(span/5));
            // All cameras share the same span. A twice-longer bar represents twice the distance.
            const cm = [5,2,1].map(n=>n*base).find(n=>n<=span/5) * (multi ? 2 : 1);
            const length = cm*width/span;
            const size = ratio * (multi ? 2 : 1);
            ctx.fillStyle = '#161616';
            ctx.font = (24*size)+'px sans-serif';
            ctx.textAlign = multi ? 'right' : 'left';
            const x = multi ? sheet.width-32*size : 32*size, y = sheet.height-35*size;
            ctx.fillRect(multi ? x-length : x,y,length,5*size);
            ctx.fillText(Number(cm.toPrecision(3))+' cm',x,y-11*size);
        }
        return sheet.toDataURL('image/png').split(',')[1];
    } finally { renderer.dispose(); renderer.forceContextLoss(); ink.dispose(); }
}
