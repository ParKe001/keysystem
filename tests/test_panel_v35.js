// 验证 panel.html v3.5：明文映射 / 卡密显示 / 复制按钮 / 设备码
// node tests/test_panel_v35.js

const fs = require("fs");

const html = fs.readFileSync("/storage/emulated/0/keysystem/admin/panel.html", "utf8");
let pass = 0, fail = 0;
function check(name, cond){
  if(cond){ pass++; console.log("OK   " + name); }
  else { fail++; console.log("FAIL " + name); }
}

console.log("=== 1. 静态检查：关键代码存在 ===");
check("有 plainMap 函数", /function plainMap\(/.test(html));
check("有 rememberPlain", /function rememberPlain\(/.test(html));
check("有 getPlain", /function getPlain\(/.test(html));
check("有 copyText", /async function copyText\(/.test(html));
check("生成时记住明文", /rememberPlain\(kh, k\)/.test(html));
check("已删除 setplain 操作", !/actName === "setplain"/.test(html));
check("已删除填明文按钮", !/data-act="setplain"/.test(html));
check("删除时清明文", /delete pm\[key\]/.test(html));

console.log("\n=== 2. 复制按钮：卡密列 ===");
check("卡密列有复制按钮", /data-copy="\$\{esc\(plain \|\| k\)\}"/.test(html));
check("复制按钮文案是「复制」", /title="\$\{plain \? "复制卡密" : "复制卡密哈希"\}"/.test(html));

console.log("\n=== 3. 复制按钮：设备码 ===");
check("设备行有复制按钮", /data-copy="\$\{esc\(d\)\}"/.test(html));
check("设备复制 title", /title="复制设备码"/.test(html));

console.log("\n=== 4. 表格列头 ===");
check("表头含「卡密」", /<th>卡密<\/th>/.test(html));
check("表头含「设备码」", /<th>设备码<\/th>/.test(html));
check("表头含「上限」", /<th>上限<\/th>/.test(html));
check("表头不含旧的「设备数」", !/<th>设备数<\/th>/.test(html));

console.log("\n=== 5. 显示逻辑 ===");
check("优先显示明文", /const plain = getPlain\(k\)/.test(html));
check("回退到哈希", /const keyShow = plain \|\| \(k\.slice\(0, 16\) \+ "\.\."\)/.test(html));
check("明文用绿色样式", /\.keycell \.plain\{color:#7ee787/.test(html));
check("明文有 plain class", /class="\$\{plain \? "plain" : ""\}"/.test(html));

console.log("\n=== 6. 剪贴板回退 ===");
check("用 navigator.clipboard", /navigator\.clipboard\.writeText/.test(html));
check("有 execCommand 回退", /execCommand\("copy"\)/.test(html));
check("复制成功改文案", /btn\.textContent = "已复制"/.test(html));
check("1.2 秒后还原", /1200\)/.test(html));

console.log("\n=== 7. 事件绑定 ===");
check("tbody 拦截 data-copy", /e\.target\.closest\("button\[data-copy\]"\)/.test(html));
check("copy 在 act 之前处理", html.indexOf('closest("button[data-copy]")')
                              < html.indexOf('closest("button[data-act]")'));

console.log("\n=== 8. 看设备弹窗支持复制 ===");
check("弹窗支持 c1/c2 复制", /\^c\(\\d\+\)\$/.test(html));
check("弹窗提示可复制", /输入 c1 \/ c2/.test(html));

console.log("\n=== 9. 设备上报拉取 ===");
check("有 fetchDeviceReports", /async function fetchDeviceReports\(/.test(html));
check("REPORT_TOPIC 与客户端一致", /ks_dev_9911_parke001/.test(html));
check("ntfy 轮询 URL", /ntfy\.sh\/\$\{REPORT_TOPIC\}\/json\?poll=1/.test(html));
check("解析 event=message", /obj\.event !== "message"/.test(html));
check("解析 payload.kh/hh", /!payload \|\| !payload\.kh \|\| !payload\.hh/.test(html));
check("去重：已在列表就跳过", /if\(devs\.includes\(hh\)\) continue/.test(html));
check("满了不加", /if\(devs\.length >= mx\) continue/.test(html));
check("拉取后保存 keys", /await saveKeys\(`pull device reports/.test(html));
check("有拉设备按钮", /id="btnPullDev"/.test(html));
check("按钮事件已绑定", /\$\("btnPullDev"\)\.addEventListener/.test(html));
check("按钮提示先连接", /if\(!state\.token\) return msg\("先连接仓库"/.test(html));

console.log("\n=== 10. 函数可运行性 ===");
// 抽出纯逻辑段测试 plainMap 逻辑
const jsStart = html.indexOf("function plainMap()");
const jsEnd = html.indexOf("/* ---------------- 渲染");
const snippet = html.slice(jsStart, jsEnd);
check("plainMap 段可抽出", snippet.length > 200);

// 用假 localStorage 跑一遍
const store = {};
const fakeLS = {
  getItem: k => (k in store ? store[k] : null),
  setItem: (k, v) => { store[k] = String(v); },
  removeItem: k => { delete store[k]; },
};
const mod = new Function("localStorage", snippet + `
  rememberPlain("aaa", "AAAA-BBBB");
  rememberPlain("bbb", "CCCC-DDDD");
  return { plainMap, getPlain };
`)(fakeLS);

check("记住两张卡密", Object.keys(mod.plainMap()).length === 2);
check("getPlain 取回明文", mod.getPlain("aaa") === "AAAA-BBBB");
check("getPlain 不存在的返回空串", mod.getPlain("zzz") === "");
check("JSON 可反序列化", JSON.parse(store.ks_plain).bbb === "CCCC-DDDD");

console.log(`\n通过 ${pass} / ${pass + fail}`);
process.exit(fail ? 1 : 0);