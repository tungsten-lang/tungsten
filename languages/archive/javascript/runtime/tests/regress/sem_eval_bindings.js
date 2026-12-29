// expect: outer undefined|5 6 7 true|7 outer undefined|outer undefined|undefined undefined undefined|9 10|undefined undefined undefined|SyntaxError undefined
const x = "outer";
function run(source) {
  const read = () => x;
  console.log(read(), typeof inc);
  if (source) {
    eval(source);
    eval("var x; x++;");
    console.log(read(), inc(), ++x, checkThis());
  }
  return read;
}
const saved = run("var x = 4; function inc() { return ++x; } function checkThis() { 'use strict'; return this === undefined; }");
console.log(saved(), x, typeof inc);
run("");

(function () {
  eval("let a = 1; const b = 2; class C {}");
  console.log(typeof a, typeof b, typeof C);
  eval("eval('var nested = 9; function next() { return ++nested; }')");
  console.log(nested, next());
  eval("'use strict'; var hidden = 1; function secret() {}");
  console.log(typeof hidden, typeof secret, typeof missing);
  try { let blocked; eval("var partial = 1; var blocked;"); }
  catch (e) { console.log(e.name, typeof partial); }
})();
