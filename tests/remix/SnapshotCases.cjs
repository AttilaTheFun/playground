// Tiny, straight-line Wasm fixtures for the snapshot reader. No compiler
// changes, imports, loops or extra entry points in the production player.
const assert = require("node:assert/strict");

const le = (n,width) => Array.from({length:width},(_,i)=>Number(BigInt(n)>>BigInt(i*8)&255n));
function leb(n) {
    return n < 128 ? [n] : [128|(n&127),...leb(n>>>7)];
}
function constant(n) {
    const bytes = leb(n);
    if (bytes.at(-1)&64) {
        bytes[bytes.length-1] |= 128;
        bytes.push(0);
    }
    return [65,...bytes]; // i32.const
}
function block(bytes) { return [...leb(bytes.length), ...bytes]; }
function section(id,bytes) { return [id, ...block(bytes)]; }
function record(op,id,args=[],text="") {
    return [op,args.length,...le(text.length,2),...le(id,8),...args.flatMap(n=>le(n,8)),...Buffer.from(text)];
}

const buttonID = 0xf000000000000007n;
function fixture({pages=1,extra=false,duplicate=false,missingElse=false,write=8448,mask=1,
                  value=1,minor=0,shape=[],planPrefix=[]}={}) {
    const schema = [
        ...Buffer.from("FTS3"),minor,0,0,0,1,0,1,5,0,0,0,0,...Buffer.from("Probe"),
        2,5,0,0,...le(0,8),...Buffer.from("ready"),
        ...le(42,4),...le(1,4),1,...le(0,7)
    ];
    schema.splice(6,2,...le(schema.length,2));
    const records = [
        record(0,1,[0],"Probe"),record(3,2,[0,0,0,0]),record(18,3,[1]),
        record(5,duplicate?2:4,[0],"Hello"),
        ...(missingElse?[]:[record(19,3)]),record(20,3),
        ...shape,record(12,buttonID,[42],"Next"),record(4,2)
    ];
    const plan = [...Buffer.from("FTV3"),minor,0,...le(records.length,2),...le(0,8),...records.flat()];
    plan.splice(8,4,...le(plan.length,4));
    const segment = (address,data)=>[0,...constant(address),11,...block(data)];
    const fn = (name,kind,index)=>[...block([...Buffer.from(name)]),kind,index];
    return [
        0,97,115,109,1,0,0,0,
        ...section(1,[1,96,0,1,127]), ...section(3,[2,0,0]),
        ...section(5,[1,1,1,pages]), ...section(6,[1,127,1,...constant(0),11]),
        ...section(7,[extra?4:3,...fn("memory",2,0),...fn("ftls_plan3",0,0),
            ...fn("ftls_action3_0",0,1),...(extra?fn("unused",0,0):[])]),
        ...section(10,[2,...block([0,...planPrefix,...constant(plan.length),11]),
            ...block([0,...constant(write),...constant(value),54,2,0,...constant(mask),11])]),
        ...section(11,[2,...segment(0,schema),...segment(16384,plan)])
    ];
}

module.exports = async function snapshotCases(page) {
    const shape = [record(28,5,[1,0]),record(29,5,[0,0,0,0])];
    const cases = [
        {},{minor:1,shape},
        {pages:2},{extra:true},{duplicate:true},{missingElse:true},
        {write:8456},{mask:0},{value:2},{write:8192},
        {minor:3},{minor:0,shape},{minor:1,shape:shape.slice(0,1)},
        {minor:1,shape:[...shape,shape[1]]},
        {minor:1,shape:[record(28,5,[2,1]),shape[1]]}
    ].map(fixture);
    for (const bytes of cases) assert(WebAssembly.validate(Uint8Array.from(bytes)));
    const results = await page.evaluate(async ({cases,whenReady,always})=>{
        const {snapshotWorker}=await import("./snapshot.js");
        const url=URL.createObjectURL(new Blob(["("+snapshotWorker.toString()+")()"],{type:"text/javascript"}));
        const worker=new Worker(url);
        const call=data=>new Promise((resolve,reject)=>{
            worker.onmessage=e=>resolve(e.data);
            worker.onerror=reject;
            worker.postMessage(data);
        });
        const results=[];
        try {
            const initial=await call({wasm:Uint8Array.from(cases[0])});
            const previous=await call({event:initial.tree.bindings[0],previous:initial});
            const wasm=Uint8Array.from(whenReady);
            const edit=await call({wasm,previous});
            const retry=await call({wasm});
            const tap=await call({previous:retry,event:retry.tree.bindings[0]});
            const broken=await call({wasm:Uint8Array.from(always),previous});
            results.push([edit.canReset,retry.state[0].value===0n,tap.canReset,broken.canReset]);
            for (const bytes of cases) {
                const first=await call({wasm:Uint8Array.from(bytes)});
                if (first.error) {results.push("plan: "+first.error); continue;}
                const event=first.tree.bindings[0];
                if (event.id!==0xf000000000000007n) throw Error("Lost node identity");
                const tap=await call({event,previous:first});
                results.push(tap.error?"action: "+tap.error:tap.state[0].value===1n?"ok":"bad write");
            }
        } finally {worker.terminate();URL.revokeObjectURL(url);}
        return results;
    },{cases,
        // i32.load slot 0, if ready then unreachable, end.
        whenReady:fixture({planPrefix:[...constant(8192),40,2,0,4,64,0,11]}),
        always:fixture({planPrefix:[0]})});
    assert.deepEqual(results,[
        [true,true,false,false],
        "ok","ok",
        "plan: Expected one fixed Wasm page",
        "plan: Unexpected SwiftUI exports",
        "plan: Duplicate SwiftUI node",
        "plan: Unexpected end of SwiftUI conditional",
        "action: Unexpected SwiftUI action write",
        "action: Unexpected SwiftUI action write",
        "action: Invalid SwiftUI state",
        "action: Unexpected SwiftUI action write",
        "plan: Unsupported SwiftUI version",
        "plan: Unsupported SwiftUI record",
        "plan: Missing shape fill",
        "plan: Unexpected shape fill",
        "plan: Unexpected corner radius"
    ]);
};
