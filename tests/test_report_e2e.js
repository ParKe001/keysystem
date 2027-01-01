// 端到端验证：客户端上报设备 → 面板拉取合并
// node tests/test_report_e2e.js

const https = require("https");

const TOPIC = "ks_dev_test_" + Date.now();   // 每次用全新主题，避免旧消息干扰
const TEST_KH = "0c6fdf755265118dbe950e184231288cecd9fc6b8bbe514598eb0c8319d94d6e";
const TEST_HH = "e2e" + "0".repeat(61);

function req(method, url, body){
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    const r = https.request({
      hostname: u.hostname, path: u.pathname + u.search, method,
      headers: body ? { "Content-Type": "application/json",
                        "Content-Length": Buffer.byteLength(body) } : {},
    }, res => {
      let b = "";
      res.on("data", d => b += d);
      res.on("end", () => resolve({ status: res.statusCode, body: b }));
    });
    r.on("error", reject);
    if(body) r.write(body);
    r.end();
  });
}

// 与 panel.html 的 fetchDeviceReports 完全相同的合并逻辑
function mergeReports(text, keys){
  const lines = text.split(/\r?\n/).filter(Boolean);
  let total = 0, added = 0;

  for(const line of lines){
    let obj;
    try{ obj = JSON.parse(line); }catch(e){ continue; }
    if(!obj || obj.event !== "message" || !obj.message) continue;

    let payload;
    try{ payload = JSON.parse(obj.message); }catch(e){ continue; }
    if(!payload || !payload.kh || !payload.hh) continue;
    total++;

    const kh = String(payload.kh);
    const hh = String(payload.hh);
    const v = keys[kh];
    if(!v) continue;

    const devs = Array.isArray(v.devices) ? v.devices.slice() : [];
    if(devs.includes(hh)) continue;

    const mx = parseInt(v.max_devices || 1, 10) || 1;
    if(devs.length >= mx) continue;

    devs.push(hh);
    v.devices = devs;
    added++;
  }
  return { total, added };
}

(async () => {
  let pass = 0, fail = 0;
  const check = (n, c) => {
    if(c){ pass++; console.log("OK   " + n); }
    else { fail++; console.log("FAIL " + n); }
  };

  console.log("=== 1. 客户端上报（模拟 KeySystem.reportDevice）===");
  const payload = JSON.stringify({ kh: TEST_KH, hh: TEST_HH, ts: Math.floor(Date.now()/1000) });
  const pub = await req("POST", `https://ntfy.sh/${TOPIC}`, payload);
  console.log("  POST 状态:", pub.status);
  check("上报返回 200", pub.status === 200);

  console.log("\n=== 2. 面板拉取 ===");
  await new Promise(r => setTimeout(r, 2500));
  const poll = await req("GET", `https://ntfy.sh/${TOPIC}/json?poll=1`);
  check("poll 返回 200", poll.status === 200);
  const lineCount = poll.body.split(/\r?\n/).filter(Boolean).length;
  console.log("  消息条数:", lineCount);
  check("拉到消息", lineCount > 0);

  console.log("\n=== 3. 合并进 devices（空设备表）===");
  const keys1 = { [TEST_KH]: { max_devices: 1, devices: [] } };
  const r1 = mergeReports(poll.body, keys1);
  console.log("  total:", r1.total, " added:", r1.added);
  console.log("  devices:", JSON.stringify(keys1[TEST_KH].devices));
  check("新增 1 台设备", r1.added === 1);
  check("设备哈希正确", keys1[TEST_KH].devices[0] === TEST_HH);

  console.log("\n=== 4. 重复拉取不重复加 ===");
  const r2 = mergeReports(poll.body, keys1);
  console.log("  total:", r2.total, " added:", r2.added);
  check("第二次新增 0", r2.added === 0);
  check("设备数仍是 1", keys1[TEST_KH].devices.length === 1);

  console.log("\n=== 5. 设备上限已满时不加 ===");
  const keys2 = { [TEST_KH]: { max_devices: 1, devices: ["other" + "0".repeat(59)] } };
  const r3 = mergeReports(poll.body, keys2);
  console.log("  added:", r3.added, " devices:", keys2[TEST_KH].devices.length);
  check("满了不加（新增 0）", r3.added === 0);
  check("设备数不变（1 台）", keys2[TEST_KH].devices.length === 1);

  console.log("\n=== 6. 上限 3 台时可以加到 2 台 ===");
  const keys3 = { [TEST_KH]: { max_devices: 3, devices: ["a" + "0".repeat(63)] } };
  const r4 = mergeReports(poll.body, keys3);
  check("新增 1 台", r4.added === 1);
  check("设备数 2", keys3[TEST_KH].devices.length === 2);

  console.log("\n=== 7. 未知卡密哈希被忽略 ===");
  const keys4 = { "deadbeef": { max_devices: 1, devices: [] } };
  const r5 = mergeReports(poll.body, keys4);
  check("未知哈希不写入", r5.added === 0);
  check("原有卡密不受影响", keys4["deadbeef"].devices.length === 0);

  console.log("\n=== 8. 畸形消息被跳过 ===");
  const garbage = [
    "not json",
    JSON.stringify({ event: "open" }),
    JSON.stringify({ event: "message", message: "not json" }),
    JSON.stringify({ event: "message", message: JSON.stringify({ kh: TEST_KH }) }),
    JSON.stringify({ event: "message", message: JSON.stringify({ hh: TEST_HH }) }),
  ].join("\n");
  const keys5 = { [TEST_KH]: { max_devices: 3, devices: [] } };
  const r6 = mergeReports(garbage, keys5);
  console.log("  total:", r6.total, " added:", r6.added);
  check("畸形消息全跳过", r6.added === 0 && r6.total === 0);

  console.log(`\n通过 ${pass} / ${pass + fail}`);
  process.exit(fail ? 1 : 0);
})();