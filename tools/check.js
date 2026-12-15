// 语法检查：node check.js <file.lua>
// luaparse 默认按 5.1 解析；以撒是 Lua 5.1（Repentogon 也是如此）。
const fs = require("fs");
const luaparse = require("luaparse");

const file = process.argv[2];
if (!file) {
  console.error("usage: node check.js <file.lua>");
  process.exit(2);
}
const src = fs.readFileSync(file, "utf8");
try {
  luaparse.parse(src, { luaVersion: "5.1", comments: false, locations: true, scope: false });
  console.log("OK  " + file + "  (" + src.split("\n").length + " lines)");
} catch (e) {
  console.error("FAIL " + file);
  console.error("  " + (e.message || e));
  process.exit(1);
}
