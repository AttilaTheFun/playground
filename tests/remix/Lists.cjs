// Model a host restoring saved rows. The Swift compiler currently emits
// empty initial collections. No row data comes from a URL or project.
const assert = require("node:assert/strict");
module.exports = async function lists(page) {
    const source=String.raw`import SwiftUI
import Isomer
import Observation
enum Badge { case leader, guest }
struct Rider: Identifiable {
    let id: Int
    var points: Int
    var active = false
    var badge: Badge? = nil
}
struct Standings: View {
    @State private var riders: [Rider] = []
    var body: some View {
        VStack {
            ForEach(riders) { rider in
                HStack {
                    Text("Rider \(rider.id)")
                    if rider.active { Text("Racing") }
                    Text("Points \(rider.points)")
                }
            }
        }
    }
}`;
    const result=await page.evaluate(async source=>{
        const {Player}=await import("./runtime.js");
        const player=new Player();
        let sample=await player.build(source);
        const seed=rows=>Object.assign(sample.state[0],{rows,value:BigInt(rows.length)});
        const rows=[[0xffffffffn,7n,1n,2n],[0n,99n,0n,0n],[0x80000000n,11n,1n,1n]];
        seed(rows);
        sample=await player.build(source);
        const ids=()=>sample.tree.root.children.map(row=>row.id);
        const original=ids();
        seed(rows.toReversed());
        sample=await player.build(source);
        const reordered=ids();
        const errors=[];
        async function reject(rows,text=source) {
            seed(rows);
            try { await player.build(text); errors.push("accepted"); }
            catch(e) { errors.push(e.message); }
        }
        await reject([...rows,rows[0]]);
        await reject(Array(33).fill(rows[0]));
        await reject([[0n,1n,0n,3n]]);
        await reject([[0n,1n,2n,0n]]);
        await reject([[0x100000000n,1n,0n,0n]]);
        await reject(rows,source.replaceAll("points","score"));
        seed(rows);
        sample=await player.build(source);
        const changed=source.replaceAll("points","score");
        let incompatible=false;
        try { await player.build(changed); }
        catch (e) { incompatible=e.canReset; }
        let failed=false;
        try { await player.build("import SwiftUI\nfunc broken(",{reset:true}); }
        catch (e) { failed=!e.canReset; }
        sample=await player.build(source);
        const recovered=ids();
        sample=await player.build(changed,{reset:true});
        return {original,reordered,errors,recovered,incompatible,failed,reset:ids()};
    },source);
    assert.equal(result.original.length,3);
    assert.deepEqual(result.reordered,[...result.original].reverse());
    assert.deepEqual(result.errors,["Repeated row id","Invalid row count","Invalid enum tag",
        "Invalid SwiftUI state","Invalid SwiftUI state","Changed the record layout of riders"]);
    assert(result.incompatible && result.failed);
    assert.deepEqual(result.recovered,result.original);
    assert.deepEqual(result.reset,[]);
};
