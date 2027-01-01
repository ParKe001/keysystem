// 验证面板 JS 的 SHA-256 / keyHash / encryptBlob 与 Python 一致
// node tests/test_panel_v3.js

const fs = require("fs");
const crypto = require("crypto");

// 从 panel.html 抽出 script，去掉依赖 DOM 的部分，只测纯函数
const html = fs.readFileSync("/storage/emulated/0/keysystem/admin/panel.html", "utf8");
const m = html.match(/<script>([\s\S]*?)<\/script>/);
let js = m[1];

// 砍掉 DOM 相关（从 "/* ---------------- 渲染" 开始）
const cut = js.indexOf("/* ---------------- 渲染");
js = js.slice(0, cut);

// 提供 TextEncoder/TextDecoder（Node 有）
const fn = new Function(js + `
  return { sha256, keyHash, hwidHash, encryptBlob, decryptBlob,
           signManifest, buildManifest, SALT_SIG, SALT_KEY, SALT_HWID, SALT_ENC };
`);
const P = fn();

let pass = 0, fail = 0;
function check(name, got, want){
  const ok = got === want;
  console.log((ok ? "OK   " : "FAIL ") + name);
  if(!ok){
    console.log("  got : " + got);
    console.log("  want: " + want);
    fail++;
  } else pass++;
}

// --- SHA-256 标准向量 ---
check("sha256('')", P.sha256(""), crypto.createHash("sha256").update("").digest("hex"));
check("sha256('abc')", P.sha256("abc"), crypto.createHash("sha256").update("abc").digest("hex"));
check("sha256('a'*1000)", P.sha256("a".repeat(1000)),
      crypto.createHash("sha256").update("a".repeat(1000)).digest("hex"));
check("sha256(fox)", P.sha256("The quick brown fox jumps over the lazy dog"),
      crypto.createHash("sha256").update("The quick brown fox jumps over the lazy dog").digest("hex"));

// --- keyHash / hwidHash ---
const k = "U8G3J-RLH29-2X89Z-FMR43";
check("keyHash", P.keyHash(k), crypto.createHash("sha256").update(k + "vN8mK3pQxZ2wLrT6").digest("hex"));
check("hwidHash", P.hwidHash("abcdef1234567890"),
      crypto.createHash("sha256").update("abcdef1234567890" + "hR4tY9uI0oP7aS3d").digest("hex"));

// --- 与已知值对账 ---
check("keyHash 已知值", P.keyHash(k),
      "6d1c4181de2182110296557d31d61a3ed00507241d73c5c2c35caff00edac730");

// --- encryptBlob 与 Python 一致 ---
const sample = JSON.stringify({abc: 1});
const enc = P.encryptBlob(sample);
console.log("\nJS encryptBlob:", enc.slice(0, 60) + "...");
check("decryptBlob 往返", P.decryptBlob(enc), sample);

// 已知 Python 产出（test_v3_crypto.py 里的）
const pySample = '{"abc123": {"banned": false, "expires": 0, "hwidHash": "", "max_devices": 1, "plan": "premium"}}';
const pyEnc = "48da2d277d7b03ea897f7776401325696baf7a35ca3c65ca11644cf3146173a1a7f5828cb1ccef5d7fc5db936e6281cfe10fb1d3b6fa876d0397eda1b586c2221f25e2e405f70a03c9adae798a9bfc232c7c446518463b81a032185211a9235c";
check("JS 解 Python 密文", P.decryptBlob(pyEnc), pySample);
check("JS 加密 == Python 加密", P.encryptBlob(pySample), pyEnc);

console.log(`\n通过 ${pass} / ${pass + fail}`);
process.exit(fail ? 1 : 0);