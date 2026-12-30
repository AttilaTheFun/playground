// A local Git remote, two independent clones, one warm MCP process per transport and a
// real file round trip through the player. No ambient Git config or network.
const assert = require("node:assert/strict");
const {execFileSync, spawn, spawnSync} = require("node:child_process");
const {once} = require("node:events");
const {randomBytes} = require("node:crypto");
const {createServer} = require("node:net");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const {createInterface} = require("node:readline");

module.exports = async function gitHandoff(base, open, source) {
    for (const asPackage of [false, true]) {
        for (const daemon of [false, true]) {
            await handoff(base, open, source, {asPackage, daemon});
        }
    }
};

async function handoff(base, open, source, {asPackage, daemon}) {
    const cli = process.env.SHAKER_CLI;
    assert(cli && path.isAbsolute(cli), "Set SHAKER_CLI to the absolute path of the Bazel binary");
    const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "shaker-handoff-")));
    const agent = path.join(root,"agent");
    const editor = path.join(root,"editor");
    const folder = "Apps/Counter";
    const screen = asPackage ? "Sources/Counter/CounterScreen.swift" : "Main.swift";
    const file = folder+"/"+screen;
    const companions = new Map([
        ["Notes.txt","Keep this outside the project.\n"],
    ]);
    if (asPackage) {
        companions.set(folder+"/Package.swift",`// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Counter",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Counter", targets: ["Counter"])],
    targets: [.executableTarget(name: "Counter")])
`);
        companions.set(folder+"/Sources/Counter/CounterApp.swift",`import SwiftUI
@main struct CounterApp: App {
    var body: some Scene { WindowGroup { CounterScreen() } }
}
`);
    }
    const remote = path.join(root,"project.git");
    const env = {PATH:process.env.PATH, HOME:root, GIT_CONFIG_NOSYSTEM:"1", GIT_ALLOW_PROTOCOL:"file",
        GIT_TERMINAL_PROMPT:"0", LANG:"C"};
    const options = cwd => ({cwd,env,encoding:"utf8",timeout:10000,stdio:["ignore","pipe","pipe"]});
    const git = (cwd,...args) => execFileSync("git",args,options(cwd));
    function commit(cwd,message) {
        const name = path.basename(cwd);
        git(cwd,"add","--",file);
        git(cwd,"-c","user.name="+name,"-c","user.email="+name+"@example.invalid","commit","-qm",message);
    }
    const branch = "counter/taps";
    let child;
    try {
        git(root,"init","-q","--bare","-b","main",remote);
        git(root,"clone","-q",remote,agent);
        fs.mkdirSync(path.dirname(path.join(agent,file)),{recursive:true});
        fs.writeFileSync(path.join(agent,file),source);
        for (const [name,content] of companions) fs.writeFileSync(path.join(agent,name),content);
        git(agent,"add","--",...companions.keys());
        commit(agent,"Add Counter");
        git(agent,"push","-qu","origin","main");
        git(agent,"switch","-qc",branch);
        const project = JSON.parse(execFileSync(cli,["project",folder],options(agent)));
        assert.equal(project.repository,agent);
        assert.equal(project.directory,path.join(agent,folder));
        assert.equal(project.kind,asPackage ? "swift-package" : "swift");
        if (asPackage) {
            assert.deepEqual(project.swiftFiles,["Package.swift","Sources/Counter/CounterApp.swift",screen]);
            const selected = JSON.parse(execFileSync(cli,["project",file],options(agent)));
            assert.equal(selected.file,path.join(agent,file));
            assert.equal(selected.repository,agent);
            assert.equal(selected.swiftFiles,undefined);
        }

        const args = [asPackage ? file : folder,"--player-url",base];
        let exchange;
        if (daemon) {
            const token = randomBytes(32).toString("hex");
            const reservation = createServer();
            reservation.listen(0, "127.0.0.1");
            await once(reservation, "listening");
            const port = String(reservation.address().port);
            await new Promise(resolve => reservation.close(resolve));
            const url = "http://127.0.0.1:"+port+"/mcp";
            child = spawn(cli,["-d","-p",port,...args],{
                cwd:agent,env:{...env,SHAKER_MCP_TOKEN:token},timeout:60000
            });
            const lines = createInterface({input:child.stderr});
            const ready = await lines[Symbol.asyncIterator]().next();
            assert.equal(ready.value,"Shaker MCP at "+url);
            // Only the agent connects to MCP. The browser receives source links.
            exchange = async message => {
                const response = await fetch(url,{
                    method:"POST", redirect:"error", signal:AbortSignal.timeout(10000),
                    headers:{"Content-Type":"application/json",Authorization:"Bearer "+token},
                    body:JSON.stringify(message)
                });
                assert.equal(response.status,200);
                assert.equal(response.headers.get("cache-control"),"no-store");
                return response.json();
            };
        } else {
            child = spawn(cli,["mcp",...args],{cwd:agent,env,timeout:60000});
            const replies = createInterface({input:child.stdout})[Symbol.asyncIterator]();
            exchange = async message => {
                child.stdin.write(JSON.stringify(message)+"\n");
                const {value,done} = await replies.next();
                assert(!done,"MCP stopped during handoff");
                return JSON.parse(value);
            };
        }
        let id = 0;
        async function request(method,params) {
            const reply = await exchange({jsonrpc:"2.0",id:++id,method,params});
            assert.equal(reply.id,id);
            assert(!reply.error,JSON.stringify(reply.error));
            return reply.result;
        }
        async function call(name,args={},refused=false) {
            const result = await request("tools/call",{name,arguments:args});
            const text = result.content[0].text;
            assert.equal(!!result.isError,refused,text);
            return refused ? text : JSON.parse(text);
        }
        await request("initialize",{protocolVersion:"2025-06-18"});
        const start = await call("inspect");
        assert.equal(start.file,path.basename(file));
        assert.equal(start.source,source);
        const change = n => source.replace("count += 1","count += "+n);
        const proposal = await call("replace_source",{revision:start.revision,source:change(2)});
        const first = await call("run",{revision:proposal.revision});
        const tap = frame => call("tap",{preview:frame.preview,id:frame.screen.buttons[0].id});
        assert.equal((await tap(first)).screen.state.count,2);
        const initial = await call("source_link",{revision:proposal.revision});
        commit(agent,"Count by two");
        git(agent,"push","-qu","origin",branch);
        git(root,"clone","-q","--branch",branch,remote,editor);

        // The phone opens the checkout via Open and explicitly saves the
        // browser download back into its own clone.
        const page = await open(base);
        await page.tap("#source");
        await page.setInputFiles("#file",path.join(editor,file));
        await page.getByText("Review and run",{exact:true}).waitFor();
        assert.equal(await page.inputValue("#code"),change(2));
        async function runAndTap(n) {
            await page.tap("#run");
            await page.waitForSelector("#editor[hidden]",{state:"attached"});
            await page.tap("#screen button");
            await page.getByText("Tapped "+n+" times",{exact:true}).waitFor();
        }
        await runAndTap(2);
        await page.tap("#remix");
        await page.fill("#code",change(3));
        await runAndTap(5);
        await page.tap("#remix");
        const [download] = await Promise.all([page.waitForEvent("download"),page.tap("#save")]);
        assert.equal(download.suggestedFilename(),"Main.swift");
        const saved = path.join(root,"reviewed.swift");
        await download.saveAs(saved);
        const reviewed = fs.readFileSync(saved,"utf8");
        assert.equal(reviewed,change(3));
        assert.equal(fs.readFileSync(path.join(editor,file),"utf8"),change(2));
        fs.renameSync(saved,path.join(editor,file));
        await page.close();
        assert.equal(git(editor,"diff","--name-only").trim(),file);
        commit(editor,"Count by three");
        git(editor,"push","-q");
        git(agent,"pull","-q","--ff-only");

        // An agent working from an old revision must re-inspect before it
        // can overwrite or share the person's change.
        const stale = {revision:proposal.revision};
        assert.match(await call("replace_source",{...stale,source:change(4)},true),/changed on disk/i);
        await call("source_link",stale,true);
        assert.equal(fs.readFileSync(path.join(agent,file),"utf8"),change(3));
        const pulled = await call("inspect");
        assert.notEqual(pulled.revision,proposal.revision);
        assert.equal(pulled.source,change(3));
        const next = await call("run",{revision:pulled.revision});
        assert.equal(next.screen.state.count,2);
        assert.equal((await tap(next)).screen.state.count,5);
        const revised = await call("source_link",{revision:pulled.revision});
        assert.notEqual(revised.url,initial.url);
        for (const [link,n] of [[revised,3],[initial,2]]) {
            assert(link.url.startsWith(base+"#swift="));
            const recipient = await open(link.url);
            assert.equal(await recipient.inputValue("#code"),change(n));
            await recipient.tap("#screen button");
            await recipient.getByText("Tapped "+n+" times",{exact:true}).waitFor();
            await recipient.close();
        }
        assert.equal(git(agent,"status","--porcelain"),"");
        assert.equal(git(agent,"show","main:"+file),source);
        for (const [name,content] of companions) assert.equal(git(agent,"show","HEAD:"+name),content);

        // Force a same-line merge conflict in the disposable clone.
        await call("replace_source",{revision:pulled.revision,source:change(4)});
        commit(agent,"Count by four");
        fs.writeFileSync(path.join(editor,file),change(5));
        commit(editor,"Count by five");
        git(editor,"push","-q");
        git(agent,"fetch","-q","origin");
        const merge = spawnSync("git",["-c","user.name=agent","-c","user.email=agent@example.invalid",
            "merge","--no-commit","origin/"+branch],options(agent));
        assert.equal(merge.status,1,merge.stderr);
        assert.equal(git(agent,"show",":1:"+file),change(3));
        assert.equal(git(agent,"show",":2:"+file),change(4));
        assert.equal(git(agent,"show",":3:"+file),change(5));
        git(agent,"merge","--abort");
        assert.equal((await call("inspect")).source,change(4));
        assert.equal(git(agent,"show","origin/"+branch+":"+file),change(5));
        assert.equal(git(agent,"status","--porcelain"),"");
        assert.equal(git(editor,"status","--porcelain"),"");
        for (const [name,content] of companions) {
            assert.equal(fs.readFileSync(path.join(agent,name),"utf8"),content);
            assert.equal(fs.readFileSync(path.join(editor,name),"utf8"),content);
        }
        assert.equal(fs.readFileSync(path.join(editor,file),"utf8"),change(5));
        console.log(daemon ? "Loopback" : "Stdio",file,
            "Git branch, browser download, warm agent pull, stale writes, recipient links and conflict recovery passed");
    } finally {
        if (child && child.exitCode===null && child.signalCode===null) {
            const closed = once(child,"close");
            if (daemon) child.kill();
            else child.stdin.end();
            await closed;
        }
        fs.rmSync(root,{recursive:true,force:true});
    }
}
