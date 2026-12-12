'use strict';
// Synthetic filesystem and Zstandard frames. No actual DSH files or settings are read.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const zlib = require('node:zlib');
const { collect } = require('../tools/dsh-usage.cjs');

const root = path.resolve('dsh-synthetic-root');
const d = '2026-12-12';
const midnight = Date.parse(d + 'T00:00:00+08:00');
function header(id = 'fake', isSeeded = false) {
  return { type:'session', version:4, id, createdAt:midnight-1000, isSeeded };
}
function call(seq, time=midnight, fields={}) {
  return { type:'assistant/message', time, seq, data:{
    message:'synthetic-never-output',
    usage: {inputTokens:3, outputTokens:2, cacheReadTokens:8,
            cacheWriteTokens:1, totalTokens:14, ...fields}
  }};
}
function frame(...events) {
  return zlib.zstdCompressSync(Buffer.from(events.map(e=>JSON.stringify(e)).join('\n')+'\n'));
}
function synthetic(files, mode='') {
  const opened=[];
  const disk = {
    lstatSync(p) {
      if (mode==='missing') throw new Error('no root');
      const name = path.basename(p);
      const isFile = path.dirname(p) === root;
      const linked = name.startsWith('link-') || (mode==='linked-root' && p===root);
      return {
        isSymbolicLink:()=>linked, isFile:()=>isFile, isDirectory:()=>!isFile,
        size:files[name]?.length, nlink:mode==='hardlink'?2:1, dev:1, ino:isFile?2:1, mtimeMs:1
      };
    },
    readdirSync(p) {
      assert.equal(p,root);
      return Object.keys(files).map(name=>({
        name, isDirectory:()=>name==='link-dir', isSymbolicLink:()=>name.startsWith('link-')
      }));
    },
    openSync(p) { opened.push(path.basename(p)); return p; },
    fstatSync(p) { return { ...disk.lstatSync(p), mtimeMs:mode==='changing'?2:1 }; },
    readFileSync(p) { return files[path.basename(p)]; },
    closeSync() {}
  };
  return { disk,opened };
}
function run(files,through=d,mode='') {
  const {disk} = synthetic(files,mode);
  return collect(root, through, disk);
}

test('multiple frames and events, China midnight, cache write counted once, anonymous output',()=>{
  const data=Buffer.concat([frame(header('synthetic-id')),
    frame(call(1,midnight-1),{type:'tool/other',data:{arguments:'synthetic-arguments'}},call(2)),
    frame(call(3),call(4,midnight+86400000))]);
  const r=run({'private-name.zstd':data});
  assert.deepEqual(r,{schema:1,status:'ok',files:1,skipped:0,rows:[
    {date:'2026-12-11',session:1,requests:1,input:12,cached:8,output:2,total:14},
    {date:d,session:1,requests:2,input:24,cached:16,output:4,total:28}]});
  assert.doesNotMatch(JSON.stringify(r), /private|synthetic|\.zstd/);
});

test('exclude inherited messages even after nested seed markers, keep distinct equal calls',()=>{
  const r=run({'base.zstd':frame(header(),call(1)),
    'fork.zstd':frame(header('child',true),call(1,midnight-2000),
      {type:'session/end-seed',data:{inherited:true}},call(2,midnight-1500),
      call(3,midnight-1000),call(4))});
  assert.deepEqual(r.rows.map(x=>x.requests),[1,1,1]);
  assert.equal(new Set(r.rows.map(x=>x.session)).size,2);
  assert.equal(r.rows.reduce((n,x)=>n+x.total,0),42);
});

test('overlapping session copies and repeated sequence numbers do not double count',()=>{
  const r=run({'a.zstd':frame(header(),call(1),call(1)),
               'b.zstd':frame(header(),call(1),call(2))});
  assert.equal(r.status,'ok');
  assert.equal(r.rows[0].requests,2);
});
test('incompatible same-session copies are rejected together',()=>{
  const r=run({'a.zstd':frame(header(),call(1)),
               'b.zstd':frame(header(),call(1,midnight+1))});
  assert.equal(r.status,'partial');
  assert.equal(r.skipped,2);
  assert.deepEqual(r.rows,[]);
});
test('invalid counts, unsupported shape, malformed JSON and partial frames are isolated',()=>{
  const data=frame(header(),call(1));
  const bad=[frame({...header(),version:5}),frame(header(),call(1,midnight,{totalTokens:13})),
    frame(header(),call(2,midnight,{outputTokens:-1})),frame(header(),call(3,midnight,{inputTokens:3.5})),
    frame(header(),{type:'assistant/message',seq:2,time:midnight,data:{}}),
    frame(header(),call(1,'2026-12-12')),frame(header(),call(1,midnight-1500)),
    zlib.zstdCompressSync(Buffer.from('{bad JSON')),data.subarray(0,data.length-3),
    Buffer.concat([data,Buffer.of(1,2,3,4)])];
  const files=Object.fromEntries(bad.map((x,i)=>[i+'.zstd',x]));
  const r=run({...files,'ok.zstd':data});
  assert.equal(r.status,'partial');
  assert.equal(r.skipped,bad.length);
  assert.equal(r.rows[0].total,14);
});
test('a valid first frame cannot conceal a truncated final frame',()=>{
  const first=frame(header(),call(1)), next=frame(call(2));
  for(let length=1;length<next.length;length++){
    const r=run({'writing.zstd':Buffer.concat([first,next.subarray(0,length)])});
    assert.deepEqual(r,{schema:1,status:'partial',files:1,skipped:1,rows:[]},'prefix '+length);
  }
  const checked=zlib.zstdCompressSync(Buffer.from(JSON.stringify(call(2))+'\n'),{
    params:{[zlib.constants.ZSTD_c_checksumFlag]:1}
  });
  assert.equal(run({'ok.zstd':Buffer.concat([first,checked])}).rows[0].requests,2);
  assert.equal(run({'bad.zstd':Buffer.concat([first,checked.subarray(0,-1)])}).status,'partial');
});
test('empty, missing, invalid date, concurrent updates and hardlinks degrade explicitly',()=>{
  assert.equal(run({}).status,'empty');
  assert.equal(run({'empty.zstd':frame(header())}).status,'empty');
  assert.equal(run({},d,'missing').status,'unavailable');
  assert.equal(run({},'2026-02-29').status,'unavailable');
  for (const mode of ['changing','hardlink']) {
    const r=run({'x.zstd':frame(header(),call(1))},d,mode);
    assert.equal(r.status,'partial');
    assert.equal(r.rows.length,0);
  }
});
test('non-session files, root links, directory links and file links are never opened',()=>{
  const files={'unrelated.json':Buffer.alloc(1),'link-dir':null,'link-file.zstd':frame(header(),call(1))};
  const {disk,opened}=synthetic(files);
  assert.equal(collect(root,d,disk).status,'partial');
  assert.deepEqual(opened,[]);
  assert.equal(run(files,d,'linked-root').status,'unavailable');
});
