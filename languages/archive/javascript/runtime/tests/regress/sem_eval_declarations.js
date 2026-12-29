// expect: undefined 3 4 5|true outside true undefined|TypeError outside|undefined undefined|4 4|3 6|true function true true
const shadow = "outside";
function test(param) {
  {
    let captured = 3;
    eval("var uninitialized; var shadow = 4; { function blockFn() { return captured; } } function param() { return 5; }");
  }
  console.log(uninitialized, blockFn(), shadow, param());
  console.log(delete shadow, shadow, delete blockFn, typeof blockFn);
  try { eval("delete shadow; var shadow = 7;"); }
  catch (e) { console.log(e.name, shadow); }
}
test(0);
(function () {
  "use strict";
  eval("var strictVar = 1; function strictFn() {}");
  console.log(typeof strictVar, typeof strictFn);
})();
const viaParameter = (eval) => {
  eval("var n = 3; function read() { return n; }");
  with ({ n: 4, read() { return this.n; } }) {
    console.log(n, read());
  }
  eval?.("var indirect = 6;");
  console.log(read(), globalThis.indirect);
};
viaParameter(eval);
eval("var globalVar; function globalFn() {}");
console.log("globalVar" in globalThis, typeof globalFn, delete globalVar, delete globalFn);
