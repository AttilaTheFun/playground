// Serialized into an opaque-origin worker. Only the pinned compiler supplies
// Wasm. Never accept an application URL, JavaScript or raw user bytecode.
export function snapshotWorker() {
    const require = (ok, reason = "Invalid SwiftUI snapshot") => {
        if (!ok) throw Error(reason);
    };
    const decoder = new TextDecoder("utf-8",{fatal:true,ignoreBOM:true});
    function reader(bytes) {
        let i = 0;
        const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
        function take(n) {
            require(n >= 0 && n <= bytes.length-i, "Truncated SwiftUI data");
            i += n;
            return bytes.subarray(i-n,i);
        }
        function number(n, method) {
            const at = i;
            take(n);
            return view[method](at,true);
        }
        const byte = () => take(1)[0];
        function leb() {
            let result = 0;
            for (let shift=0;shift<=28;shift+=7) {
                const b = byte();
                result += (b & 127) * 2**shift;
                if (b < 128 && result <= 0xffffffff) return result;
            }
            throw Error("Invalid Wasm length");
        }
        return {take, byte, leb, text:n=>decoder.decode(take(n)),
            short:()=>number(2,"getUint16"), word:()=>number(4,"getUint32"),
            cell:()=>number(8,"getBigUint64"), done:()=>i===bytes.length};
    }

    // This is the FTV3 compiler's closed set of sections. In particular,
    // require one fixed page, no start, imports, tables or passive data.
    function verify(bytes) {
        require(bytes instanceof Uint8Array && bytes.length <= 1048576);
        const r = reader(bytes);
        require(r.word() === 0x6d736100 && r.word() === 1);
        const sections = new Map();
        while (!r.done()) {
            const code = r.byte();
            require([1,3,5,6,7,10,11].includes(code) && !sections.has(code),"Unsupported SwiftUI module section");
            sections.set(code,reader(r.take(r.leb())));
        }
        const section = id => {require(sections.has(id)); return sections.get(id);};
        const types = section(1), signatures = [];
        const count = types.leb();
        require(count <= 256);
        for (let i=0;i<count;i++) {
            require(types.byte()===0x60);
            const arity = types.leb();
            require(arity<=1 && (!arity || types.byte()===127) && types.leb()===1 && types.byte()===127);
            signatures.push(arity);
        }
        const functions = section(3), arities = [];
        const n = functions.leb();
        require(n>0 && n<=256);
        for (let i=0;i<n;i++) {
            const type = functions.leb();
            require(type<count);
            arities.push(signatures[type]);
        }
        const memory = section(5);
        require(memory.leb()===1 && memory.byte()===1 && memory.leb()===1 && memory.leb()===1,"Expected one fixed Wasm page");
        const globals = section(6);
        require(globals.leb()===1 && globals.byte()===127 && globals.byte()===1 &&
            globals.byte()===65 && globals.byte()===0 && globals.byte()===11);
        const data = section(11);
        const segments = data.leb();
        require(segments===1 || segments===2);
        let schema;
        for (let i=0;i<segments;i++) {
            require(data.leb()===0 && data.byte()===65 && data.leb()===(i?16384:0) && data.byte()===11);
            const raw = data.take(data.leb());
            if (i===0) schema = readSchema(raw);
            else require(raw.length<=49152);
        }
        const expected = new Set(["memory","ftls_plan3",...schema.actions.map((_,i)=>"ftls_action3_"+i)]);
        const exports = section(7);
        const size = exports.leb();
        require(size===expected.size,"Unexpected SwiftUI exports");
        for (let i=0;i<size;i++) {
            const name = exports.text(exports.leb()), kind = exports.byte(), index = exports.leb();
            require(expected.delete(name));
            require(name==="memory" ? kind===2 && index===0 : kind===0 && arities[index]===0);
        }
        const code = section(10);
        require(code.leb()===n);
        for (let i=0;i<n;i++) code.take(code.leb());
        for (const part of sections.values()) require(part.done());
        return {schema,module:new WebAssembly.Module(bytes)};
    }

    function cell(type,value) {
        require((type===1 && value<=0xffffffffn) || (type===2 && value<=1n),"Invalid SwiftUI state");
        return value;
    }

    function readSchema(bytes) {
        const r = reader(bytes);
        require(bytes.length<=8192 && r.text(4)==="FTS3");
        const minor=r.short();
        require(minor<=2 && r.short()===bytes.length,"Unsupported SwiftUI version");
        const slots=r.byte(), inputs=r.byte(), count=r.byte(), nameLength=r.byte();
        require(slots<=32 && inputs===0 && count<=64 && r.word()===0,"Unsupported SwiftUI schema or inputs");
        function name(length) {
            const value = r.text(length);
            require(length<=128 && /^[a-zA-Z_][a-zA-Z_0-9]*$/.test(value));
            return value;
        }
        const screen = name(nameLength), state=[], actions=[];
        let collection=-1;
        function descriptor() {
            const length=r.byte(), count=r.byte(), key=r.byte();
            require(count>=1 && count<=8 && key<count && r.byte()===32,"Invalid record size");
            const record=name(length), fields=[], enums=new Map();
            for (let i=0;i<count;i++) {
                const type=r.byte(), length=r.byte(), enumLength=r.byte(), cases=r.byte();
                const field=name(length);
                require(!fields.some(f=>f.field===field),"Repeated record field");
                if (type===9) {
                    require(cases>=1 && cases<=32);
                    const tag=name(enumLength), names=Array.from({length:cases},()=>name(r.byte()));
                    require(new Set(names).size===cases,"Repeated enum case");
                    const signature=names.join(",");
                    require(!enums.has(tag) || enums.get(tag)===signature,"Inconsistent enum");
                    enums.set(tag,signature);
                    fields.push({field,type,tag,names});
                } else {
                    require((type===1 || type===2) && !enumLength && !cases);
                    fields.push({field,type});
                }
            }
            require(fields[key].field==="id" && fields[key].type===1,"Expected Int id");
            return {record,key,fields};
        }
        for (let i=0;i<slots;i++) {
            const type=r.byte(), length=r.byte();
            require(r.short()===0);
            const value=r.cell(), key=name(length);
            require(!state.some(s=>s.key===key));
            if (type===7) {
                require(minor===2 && collection===-1 && !value,"Invalid SwiftUI collection");
                collection=i;
                state.push({type,key,value,layout:descriptor(),rows:[]});
            } else state.push({type,key,value:cell(type,value)});
        }
        require(minor!==2 || collection!==-1,"Missing SwiftUI collection");
        for (let i=0;i<count;i++) {
            const id=r.word(), mask=BigInt(r.word());
            require(id && !actions.some(a=>a.id===id) && mask < (1n<<BigInt(slots)));
            require(r.byte()===1 && r.take(7).every(v=>!v));
            require(collection<0 || !(mask & (1n<<BigInt(collection))),"Collection is read-only");
            actions.push({id,mask});
        }
        require(r.done());
        return {screen,state,actions,minor};
    }

    function snapshot(bytes, schema) {
        const r=reader(bytes);
        require(bytes.length<=49152 && r.text(4)==="FTV3" && r.short()===schema.minor);
        const count=r.short();
        require(count>=1 && count<=1024 && r.word()===bytes.length && !r.word());
        const arity=[1,-1,-1,4,0,1,0,0,1,0,1,1,1,1,0,0,0,1,1,0,0,1,4,5,2,1];
        if (schema.minor>=1) Object.assign(arity,{28:2,29:4,30:4,56:1,57:1});
        const rows=[];
        for (let i=0;i<count;i++) {
            const op=r.byte(), n=r.byte(), length=r.short(), id=r.cell();
            require(id!==0n && n===arity[op] && length<=32768 &&
                (!length || [0,5,7,12,16].includes(op)),"Unsupported SwiftUI record");
            const args=Array.from({length:n},()=>r.cell());
            rows.push({op,id,args,text:r.text(length)});
        }
        require(r.done());
        const ids=new Set(), bindings=[];
        let at=0;
        function read(op, target) {
            const row=rows[at++];
            require(row && row.op===op);
            if (target===undefined) {
                require(!ids.has(row.id),"Duplicate SwiftUI node");
                ids.add(row.id);
            } else require(row.id===target);
            return row;
        }
        function integer(n, max, min=0) {
            require(n>=BigInt(min) && n<=BigInt(max));
            return Number(n);
        }
        const raw=new DataView(new ArrayBuffer(8));
        function real(n,min=0,max=65536) {
            raw.setBigUint64(0,n,true);
            const v=raw.getFloat64(0,true);
            require(v>=min && v<=max);
            return v;
        }
        const flag = n => integer(n,1);
        const screen=read(0);
        require(screen.text===schema.screen);
        const navigation=flag(screen.args[0]);
        const scheme=rows[at]?.op===17 ? integer(read(17,screen.id).args[0],2,1) : 0;
        function children(end, depth) {
            const list=[];
            while (rows[at]?.op!==end) list.push(view(depth+1));
            return list;
        }
        function view(depth) {
            require(depth<=32 && at<rows.length,"Invalid SwiftUI nesting");
            const op=rows[at].op;
            require(op!==20,"Unexpected end of SwiftUI conditional");
            require(op!==29,"Unexpected shape fill");
            const {id,args,text}=read(op);
            const node={id,op,text,modifiers:[]};
            switch (op) {
            case 3: case 25:
                if (op===3) {
                    node.horizontal=flag(args[0]);
                    node.alignment=integer(args[1],2);
                    if (flag(args[2])) node.spacing=real(args[3],-65536);
                    else require(!args[3]);
                } else node.alignment=integer(args[0],8);
                node.children=children(4,depth);
                read(4,id);
                break;
            case 5: flag(args[0]); break;
            case 6:
                while (rows[at]?.op!==9) {
                    const part=rows[at]?.op;
                    if (part===7) node.text+=read(7,id).text;
                    else if (part===8) node.text+=String(integer(read(8,id).args[0],0xffffffff)|0);
                    else {
                        const choice=flag(read(21,id).args[0]);
                        const yes=read(7,id).text, no=read(7,id).text;
                        node.text+=choice ? yes : no;
                    }
                }
                read(9,id);
                break;
            case 12:
                node.action=integer(args[0],0xffffffff,1);
                require(schema.actions.some(a=>a.id===node.action));
                bindings.push({id,action:node.action});
                break;
            case 18: {
                const yes=flag(args[0]);
                node.children=yes ? children(19,depth) : [];
                read(19,id);
                if (!yes) node.children=children(20,depth);
                read(20,id);
                break;
            }
            case 28:
                node.shape=integer(args[0],4);
                require(node.shape===1 || !args[1],"Unexpected corner radius");
                node.radius=real(args[1]);
                require(rows[at]?.op===29,"Missing shape fill");
                node.fill=read(29,id).args.map(v=>real(v,0,1));
                break;
            default: throw Error("Unsupported SwiftUI view");
            }
            while ([10,11,13,14,15,16,22,23,24,30,56,57].includes(rows[at]?.op)) {
                const modifier=rows[at].op;
                const {args:a,text}=read(modifier,id);
                let values=[];
                switch (modifier) {
                case 10: values=[integer(a[0],10)]; break;
                case 11: values=[integer(a[0],7)]; break;
                case 13: require(op===12); values=[integer(a[0],2)]; break;
                case 22: case 30: values=a.map(v=>real(v,0,1)); break;
                case 56: values=[integer(a[0],2)]; break;
                case 57: values=[integer(a[0],8)]; break;
                case 23:
                    for (const i of [0,2]) require(integer(a[i],2)===1 || !a[i+1]);
                    values=[Number(a[0]),real(a[1]),Number(a[2]),real(a[3]),integer(a[4],8)];
                    break;
                case 24: values=[integer(a[0],15,1),real(a[1],-65536)]; break;
                }
                node.modifiers.push({op:modifier,values,text});
            }
            return node;
        }
        const root=view(1);
        require(at===count);
        return {root,navigation,scheme,bindings};
    }

    // FTLS 3.2 accepts a read-only vector. Regenerate both banks from the
    // same logical rows so unused fields, rows and reserved bytes stay zero.
    function writeRows(mem,{layout,rows,value}) {
        require(Array.isArray(rows) && rows.length<=32 && BigInt(rows.length)===value,"Invalid row count");
        const ids=new Set();
        for (const [i,row] of rows.entries()) {
            require(Array.isArray(row) && row.length===layout.fields.length,"Invalid row width");
            const id=row[layout.key];
            require(!ids.has(id),"Repeated row id");
            ids.add(id);
            for (const [j,field] of layout.fields.entries()) {
                const v=row[j];
                require(typeof v==="bigint" && v>=0n,"Invalid field");
                if (field.type===9) require(v<=BigInt(field.names.length),"Invalid enum tag");
                else cell(field.type,v);
                for (const base of [9216,12800]) mem.setBigUint64(base+64*i+8*j,v,true);
            }
        }
    }

    // Each invocation starts from the original image. The host retains the
    // only durable state, even when an action traps halfway through a write.
    function invoke(program, state, action) {
        const {module,schema}=program;
        const guest = new WebAssembly.Instance(module,{}).exports;
        const page = new Uint8Array(guest.memory.buffer);
        require(page.length===65536);
        const mem = new DataView(page.buffer);
        for (const [index,slot] of state.entries()) {
            if (slot.type===7) writeRows(mem,slot);
            mem.setBigUint64(8192+index*8,slot.value,true);
            mem.setBigUint64(8448+index*8,slot.value,true);
        }
        const before=page.slice();
        if (action!==undefined) {
            const i=schema.actions.findIndex(a=>a.id===action);
            require(i>=0);
            const mask=BigInt(guest["ftls_action3_"+i]()>>>0);
            require((mask & ~schema.actions[i].mask)===0n,"Invalid action mask");
            const updated=state.map((slot,index)=>{
                if (!(mask & (1n<<BigInt(index)))) return slot;
                const offset=8448+index*8;
                const value=cell(slot.type,mem.getBigUint64(offset,true));
                before.set(page.subarray(offset,offset+8),offset);
                return {...slot,value};
            });
            require(page.every((b,i)=>b===before[i]),"Unexpected SwiftUI action write");
            return updated;
        }
        const n=guest.ftls_plan3();
        require(n>=16 && n<=49152);
        require(page.every((b,i)=>(i>=16384 && i<16384+n) || b===before[i]),"Unexpected SwiftUI plan write");
        return snapshot(page.slice(16384,16384+n),schema);
    }

    class IncompatibleState extends Error {}
    let program;
    self.onmessage = ({data}) => {
        try {
            if (data.wasm) program=verify(data.wasm);
            const {screen,state:defaults}=program.schema;
            const prior=data.previous?.screen===screen ? data.previous.state : [];
            let state=defaults.map(slot=>{
                const old=prior.find(previous=>previous.key===slot.key);
                if (!old) return slot;
                if (old.type!==slot.type) throw new IncompatibleState("Changed the type of "+slot.key);
                if (slot.type===7) {
                    if (JSON.stringify(slot.layout)!==JSON.stringify(old.layout))
                        throw new IncompatibleState("Changed the record layout of "+slot.key);
                    return {...slot,value:old.value,rows:old.rows};
                }
                return {...slot,value:cell(slot.type,old.value)};
            });
            if (data.event) {
                const {id,action}=data.event;
                const current=invoke(program,state);
                require(current.bindings.some(b=>b.id===id && b.action===action),"Inactive SwiftUI action");
                state=invoke(program,state,action);
            }
            let tree;
            try {
                tree=invoke(program,state);
            } catch (error) {
                // Offer to reset a replacement screen only when its own
                // defaults actually draw. Never reset a failed tap.
                if (error instanceof WebAssembly.RuntimeError && data.wasm && !data.event && prior.length) {
                    invoke(program,defaults);
                    throw new IncompatibleState("The edited screen trapped with the previous values");
                }
                throw error;
            }
            postMessage({screen,state,tree});
        } catch (e) {
            postMessage({canReset:e instanceof IncompatibleState, error:e instanceof WebAssembly.RuntimeError
                ? "SwiftUI action trapped or exceeded its work limit." : e.message});
        }
    };
}

// Render a validated tree with ordinary DOM controls. Swift never supplies
// a tag, style declaration, URL, HTML fragment or executable callback.
export function renderScreen(tree, tap) {
    const make = name => document.createElement(name);
    const page=make("div");
    page.className="swift-screen";
    page.style.colorScheme=["light dark","light","dark"][tree.scheme];
    const align=["center","center start","center end","start center","end center",
        "start start","start end","end start","end end"];
    const fonts=[34,28,22,20,17,17,16,15,13,12,11];
    const colors=["CanvasText","GrayText","#e54842","#ee821d","#087bf4","#248349","#ac5ed3","#ec4381"];
    const rgba = v => "rgba("+v.slice(0,3).map(n=>n*255).join(",")+","+v[3]+")";
    let title, titleMode;
    function build(node) {
        let view=make(node.op===12?"button":"div");
        const control=view;
        switch (node.op) {
        case 3:
            view.style.display="flex";
            view.style.flexDirection=node.horizontal?"row":"column";
            view.style.alignItems=["center","flex-start","flex-end"][node.alignment];
            view.style.justifyContent="center";
            view.style.gap=Math.max(0,node.spacing??8)+"px";
            break;
        case 25:
            view.style.display="grid";
            view.style.placeItems=align[node.alignment];
            break;
        case 18: view.style.display="contents"; break;
        case 12:
            view.type="button";
            view.dataset.nodeId=String(node.id);
            view.textContent=node.text;
            view.onclick=()=>tap(node.id,node.action);
            break;
        case 28:
            view.className="swift-shape";
            view.setAttribute("aria-hidden","true");
            view.style.backgroundColor=rgba(node.fill);
            view.style.borderRadius=["0",node.radius+"px","50%","100vmax","50%"][node.shape];
            if (node.shape===2) {
                view.style.width="auto";
                view.style.aspectRatio="1";
            }
            break;
        default: view.textContent=node.text;
        }
        for (const [index,child] of (node.children??[]).entries()) {
            const part=build(child);
            if (node.op===25) part.style.gridArea="1 / 1";
            if (index && node.spacing<0)
                part.style[node.horizontal?"marginInlineStart":"marginTop"]=node.spacing+"px";
            view.append(part);
        }
        for (const {op,values:v,text} of node.modifiers) {
            const style=view.style;
            if (op===10) {
                style.fontSize=fonts[v[0]]+"px";
                style.fontWeight=v[0]===4?"600":"400";
            } else if (op===11) style.color=colors[v[0]];
            else if (op===13) control.dataset.style=["plain","border","tint"][v[0]];
            else if (op===16) title=text;
            else if (op===22) style.color=rgba(v);
            else if (op===30) style.backgroundColor=rgba(v);
            else if (op===56) titleMode=v[0];
            // The subset currently has no SwiftUI ScrollView descendants.
            else if (op===57) continue;
            else {
                const wrapper=make("div");
                wrapper.append(view);
                view=wrapper;
                if (op===14 || op===23) {
                    const frame=op===14?[2,0,2,0,0]:v;
                    const length=i=>frame[i]===0?"auto":frame[i]===1?frame[i+1]+"px":"100%";
                    if (node.op===28) {
                        if (frame[1] || frame[3]) control.style.flex="none";
                        if (frame[0]===1 && (node.shape!==2 || frame[2]!==1)) control.style.width=frame[1]+"px";
                        if (frame[2]===1) control.style.height=frame[3]+"px";
                        if (node.shape===2 && frame[0]===1 && frame[2]===1)
                            control.style.width=control.style.height=Math.min(frame[1],frame[3])+"px";
                    }
                    // A fixed frame aligns even an oversized child. An auto
                    // grid track grows to fit the child and loses that offset.
                    if (frame[0]===1) wrapper.style.gridTemplateColumns="minmax(0,1fr)";
                    if (frame[2]===1) wrapper.style.gridTemplateRows="minmax(0,1fr)";
                    Object.assign(wrapper.style,{display:"grid",placeItems:align[frame[4]],
                        width:node.op===28 && !frame[0] ? "100%" : length(0),height:length(2)});
                } else if (op===15) wrapper.style.padding="16px";
                else if (op===24) {
                    const prefix=v[1]<0?"margin":"padding";
                    ["Top","InlineStart","Bottom","InlineEnd"].forEach((edge,i)=>{
                        if (v[0] & (1<<i)) wrapper.style[prefix+edge]=v[1]+"px";
                    });
                }
            }
        }
        return view;
    }
    const content=build(tree.root);
    if (tree.navigation && title) {
        const heading=make("h2");
        heading.textContent=title;
        if (titleMode===1) Object.assign(heading.style,{fontSize:"17px",alignSelf:"center"});
        page.append(heading);
    }
    page.append(content);
    return page;
}
