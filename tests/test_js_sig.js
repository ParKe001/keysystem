// 验证 Web 面板里的签名算法与 Python/Lua 完全一致
// node test_js_sig.js

const SALT = "kS7xQ2mV9pLzR4tB";

function mul32(a, b){
  const a1 = a & 0xFFFF, a2 = (a >>> 16) & 0xFFFF;
  const b1 = b & 0xFFFF, b2 = (b >>> 16) & 0xFFFF;
  const low = a1 * b1;
  const mid = ((a1 * b2) & 0xFFFF) + ((a2 * b1) & 0xFFFF);
  return ((low + (mid & 0xFFFF) * 65536) >>> 0);
}

function fnv1a32(str){
  const bytes = Buffer.from(str, "utf8");
  let h = 2166136261;
  for(const b of bytes){
    h = (h ^ b) >>> 0;
    h = mul32(h, 16777619);
  }
  return h >>> 0;
}

function hex8(n){ return (n >>> 0).toString(16).padStart(8, "0"); }

function buildManifest(keys){
  return Object.keys(keys).sort().map(k => {
    const v = keys[k] || {};
    return [k, String(v.plan||"basic"), String(parseInt(v.expires||0,10)||0),
            String(v.hwid||""), v.banned?"true":"false",
            String(parseInt(v.max_devices||1,10)||1)].join("|");
  }).join("\n");
}

function signManifest(m){ return hex8(fnv1a32(SALT+m)) + hex8(fnv1a32(m+SALT)); }

const keys = { "AAAAA-BBBBB": {plan:"premium", expires:0, hwid:"", banned:false, max_devices:1} };
const m = buildManifest(keys);
const sig = signManifest(m);

console.log("manifest =", JSON.stringify(m));
console.log("js  sig  =", sig);
console.log("py  sig  = f98cdd78708cb5c8");

if(sig !== "f98cdd78708cb5c8"){
  console.error("[FAIL] 签名不一致!");
  process.exit(1);
}
console.log("\n[OK] JS / Python / Lua 三方签名一致");