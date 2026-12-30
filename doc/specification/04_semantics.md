# 4. Semantics

This chapter describes the meaning of Tungsten programs: how expressions are evaluated, how names resolve, how control structures transfer control, and how values behave. It is written in precise informal English. Runtime representation details appear only when they affect observable language behavior; the bit-level encoding of values is specified separately in the WValue documents.

Version: 2026.07.04

## 4.1 Evaluation model

A Tungsten system executes a program by evaluating a sequence of top-level forms in order. Evaluation of a form produces a _value_. Values are objects (see _Object Model_); every value has a class that determines its methods.

Evaluation is ordinarily strict (eager): operands of an operator or arguments of a call are evaluated before the operation or call proceeds, except where a construct is defined to be lazy or short-circuiting.

Side effects (I/O, mutation of objects, assignment to variables) occur in the order implied by left-to-right evaluation of subexpressions and sequential execution of statements in a block, unless a construct specifies otherwise (for example, short-circuit boolean operators or concurrent forms).

### 4.1.1 Program entry

There is no required entry-point function. A source file is a script:

1. Load and parse the file as a program.
2. Evaluate each top-level form from first to last.
3. After the last form, the process exits. The exit status is `0` on success, non-zero on fatal error (implementation-defined codes include syntax failure).

Definitions (`+ Class`, `trait`, `-> method`, `fn`, `use`) take effect when evaluated: classes and methods become available to later forms in the same program. Mutual recursion among methods is permitted once all participating definitions have been evaluated.

When a program is compiled to a native binary, the same top-to-bottom order is preserved for initialization; the resulting executable then runs that initialization and any residual top-level expressions as program startup.

### 4.1.2 `use` and loading

Evaluating `use path` loads another compilation unit, evaluates it (unless already loaded, at the implementation's discretion for caching), and makes its exported definitions available. Cyclic loads and duplicate loads are handled in an implementation-defined manner; a conforming implementation **must** document whether re-`use` re-executes the file or is a no-op.

## 4.2 Values and truthiness

Every expression yields a value. The set of values includes at least:

* the singletons `nil`, `false`, and `true`
* integers (fixed-width inline integers and arbitrary-precision integers)
* floating-point numbers and exact decimals
* strings, symbols, arrays, hashes, ranges, and other core objects
* user-defined class instances
* classes and modules themselves (as objects)
* closures / blocks

### 4.2.1 Truthiness

Conditional contexts — `if`, `unless`, `while`, `until`, `case` guards, boolean operators that branch, and any construct described as testing a condition — interpret values as true or false according to **truthiness**.

**Only `nil` and `false` are falsey.** Every other value is truthy, including:

* `true`
* `0` and `0.0`
* empty strings `""`
* empty arrays `[]` and empty hashes `{}`
* user objects

This rule matches the WValue design invariant: truthiness is the unsigned comparison _value > 1_ on the encoded representation, where `nil` and `false` occupy the two lowest singleton encodings. See [WValue overview](../WVALUE.md) and [WValue encoding](wvalue_encoding.md).

Equivalently, at the language level:

    truthy?(v)  ≡  (v != nil) && (v != false)

### 4.2.2 Equality and identity

`==` and related comparisons are methods (or built-in fast paths that preserve method semantics for core types). The default on `Object` defines `!=` in terms of `==`. Case dispatch may use `===` (case equality), which defaults to `==` unless overridden.

Identity versus structural equality for collections is defined by the classes involved; a strictly conforming program **must not** assume pointer identity for immutable immediates that the runtime may intern or tag.

Arrays and hashes compare structurally. Hash equality is independent of insertion order, and structurally equal built-in collections return equal values from the public `hash` method, including recursive collections. Mutable arrays and hashes used *as hash-table keys* remain identity-keyed so mutating their contents cannot make an existing key unreachable; public structural hashing does not change that table-key rule.

### 4.2.3 Hash iteration order

Hashes iterate in **insertion order**, on every conforming engine. This is a guaranteed language semantic, not an implementation detail:

* A hash literal iterates in source order.
* `each`, `keys`, `values`, `to_s`, and everything built on them (`merge`, `invert`, `transform_*`, the `Enumerable` surface, JSON serialization) observe the same order.
* Overwriting an existing key's value keeps the key's original position.
* Deleting a key removes it without disturbing the relative order of the others.
* Inserting a key that is not present — including re-inserting a previously deleted key — appends it at the end.
* During an active `each`, overwriting a live value and deleting an entry are allowed. Inserting a new key raises an error; this prevents growth or compaction from invalidating the live traversal.

Programs may rely on this order; conversely, programs must not rely on any relationship between iteration order and key hash values.

### 4.2.4 Slices of arrays

Indexing an array with a range answers a _slice_: an array that shares its elements with the original. A write to either shows in the other, on every engine and for boxed, typed and byte arrays alike:

    a = [1, 2, 3, 4, 5]
    s = a[1..3]
    s[0] = 20                       # a is [1, 20, 3, 4, 5]
    a[2] = 30                       # s is [20, 30, 4]

The range may also be held in a variable: `r = 1..3` and `a[r]` cut the same slice. A slice of a slice shares with the original too. `dup` answers a copy that shares nothing. A slice of a string is a value of its own.

A slice shows fixed positions of the shared elements, and these rules hold when a size changes:

* A slice that grows (`push`, `unshift`, `insert`, a store past its end) first moves to elements of its own. From then on it shares nothing.
* A slice that shrinks (`pop`, `shift`, `delete_at`, `clear`) keeps sharing. `delete_at` moves the later elements of the slice down, which the original shows.
* The original may grow and shrink without losing its slices. When it moves its elements (`unshift`, `insert`, `delete_at`, `sort!`), a slice shows what is at its positions afterwards. An element that the original has popped stays in the slice until something is stored in its place.

`freeze` makes a slice read-only:

    r = a[1..3].freeze
    r[0] = 9                        # FrozenError: can't modify frozen Array
    a[1] = 9                        # allowed, and r[0] is 9

`freeze` marks one array, not the shared elements: the original stays writable, and so do its other slices. Freezing the original likewise leaves the slices cut before writable; a slice cut from a frozen array is frozen. `frozen?` tells about the receiver alone. A frozen array raises a `FrozenError` for every store and every method that changes it, also inside a function with a typed array parameter.

Like `Hash#freeze`, it also freezes what the array holds: the arrays and hashes inside, at every depth. With `rows = [[1, 2], [3, 4], [5, 6]]`, `rows[0..1].freeze` freezes the first two rows, which `rows` holds as well. `rows[0] = [7]` is still allowed, `rows[0][0] = 7` is not.

Two limits apply:

* A slice and its original overlap. They **must not** be passed together to a function with typed array parameters that stores into one of them, because such a function may rely on its array parameters being separate. Two slices without a common element are separate.
* A native function that writes through the address of an array's elements, such as a BLAS routine, a GPU kernel or a raw `ccall`, does not look at the mark.

## 4.3 Scoping and environments

Names are resolved in an _environment_: a chain of variable maps with a current _self_ (the receiver of the active method).

### 4.3.1 Kinds of names

| Kind | Written as | Scope |
|------|------------|--------|
| Local variable | `name` | Innermost block / method / program scope that assigned it |
| Method / function | `name` | Class, trait, module, or top-level, as defined |
| Instance field | `@name` | Current object (`self`) |
| Positional arg (arity form) | `@1`, `@2`, … | Current method with arity shorthand |
| Class / constant | `Name`, `A:B` | Lexical / namespace lookup |
| Keyword singleton | `self`, `true`, `false`, `nil` | Language-defined |

Assignment to a bare identifier creates or updates a local variable in the current local scope. Reading an unbound local is an error, reported before the program runs when the implementation can tell. A number, a space and an unbound word (`5 widgets`) is not such a read: it is a quantity in a unit of that name.

### 4.3.2 Method scope

On entry to a method:

1. A new local environment is created, chained to the appropriate outer environment for closures.
2. Parameters are bound to argument values.
3. `self` is bound to the receiver.
4. For parameters written `@x`, the corresponding instance field on `self` is assigned.
5. The method body is evaluated.
6. The value of the last expression, or of an explicit `return`, is the method's result.

Class methods bind `self` to the class object.

#### Array parameters are separate arrays

When a function outside a class declares the types of its parameters and stores into the elements of an array parameter by index, every other array parameter that it uses **must** refer to separate memory. Passing the same array twice, or a slice together with its original, violates this rule:

    -> smooth(out, src, n) (f64[] f64[] i64) i64
      i = 1
      while i < n - 1
        out[i] = (src[i - 1] + src[i + 1]) / ~2.0
        i += 1
      0

    smooth(b, a, n)                 # two arrays
    smooth(a[0..9], a[10..19], 10)  # two parts without a common element
    smooth(a, a, n)                 # error

An implementation may therefore keep an element of `src` in a register, or compute several elements at once, while the function stores into `out`. The rule covers the parameters themselves. It does not cover

* arrays that the function only reads: `dot(a, a, n)` is valid;
* a parameter that the function assigns, which may refer to another array by then;
* stores through another variable. A function that is meant to work in place says so by giving the array a second name (`into = out`) and storing through that;
* the methods of a class.

A development build and the interpreter raise an `ArgumentError` on entry to the function. It names the function and both parameters. A `--release` build does not check, and the result of such a call is undefined.

### 4.3.3 Blocks and closures

A block or lambda captures its surrounding local environment. When the block is invoked (`yield`, `.call`, or an implicit block argument), its parameters are bound and its body runs with that captured environment (plus any block-local bindings). Closures may outlive the activation that created them.

### 4.3.4 `self` and `super`

* `self` denotes the current receiver.
* A bare method call with no explicit receiver is sent to `self` (or resolved as a local / top-level function, according to lookup order below).
* `super` invokes the inherited implementation of the current method.

## 4.4 Assignment

### 4.4.1 Simple assignment

    x = expression

evaluates _expression_, binds the result to the local name `x` in the current scope, and yields that result as the value of the assignment expression.

### 4.4.2 Instance assignment

    @field = expression

stores into the named field of `self`. Reading `@field` loads that field. Accessing an undefined field is implementation-defined (typically `nil` or an error); a conforming implementation **must** document the choice.

### 4.4.3 Compound and multiple assignment

Compound assignment `x += y` evaluates as updating `x` with the result of the corresponding binary operator.

Multiple assignment binds several targets at once:

    a, b = b, a               # swap
    q, r = divmod(n, d)       # from an Array a call returns
    x, y = 1, 2
    (a, b), c = [[1, 2], 3]   # nested target list
    head, *rest = list        # rest: Array of the remaining elements
    *init, last = list
    @x, h[k], obj.y = 1, 2, 3 # any assignable target

The right-hand side is evaluated completely before any target is written, so
`a, b = b, a` exchanges the values. A comma-separated right-hand side is an
Array of its expressions. The value is then spread over the targets from left
to right: an Array supplies one element per target, and missing elements are
`nil`; any other value is treated as a one-element Array (`a, b = 5` binds
`a = 5`, `b = nil`). The `*` target, at most one per list, receives an Array
of the elements the targets before and after it leave (possibly empty). A
nested `( … )` target spreads its element again. The value of a multiple
assignment is its right-hand side.

`a <> b` is shorthand for `a, b = b, a`.

A swap or parallel assignment of machine-typed locals compiles to plain
register moves; no Array is built when the right-hand side is a literal list
with one expression per target.

### 4.4.4 Attribute writes

A call written as a setter (`obj.name = value`) is a method send of `name=` with argument `value`.

## 4.5 Method dispatch

### 4.5.1 Overview

A method call has a receiver, a method name, arguments, and an optional block. Dispatch proceeds as follows:

1. Evaluate the receiver (defaulting to the implicit receiver for bare calls).
2. Evaluate the arguments left to right.
3. Locate a method implementation for the receiver's class (or for the class object, when the receiver is a class and the method is a class method).
4. If the receiver is a closure and the name is `call`, invoke the closure.
5. If the name is `new` and the receiver is a class, allocate and initialize an instance.
6. Otherwise invoke the located method with `self` bound to the receiver.
7. If no method is found, the call fails (via `method_missing` where supported, or with a fatal error).

Lookup walks the class's own methods, then included trait methods as merged into the class, then the superclass chain, toward the root (`Object`, then `BlankSlate`, unless an alternate hierarchy is used).

Details of metaclasses, singleton methods, and arity overloading are in _Object Model_.

### 4.5.2 Operators as methods

Binary operators on user-defined objects are evaluated by sending the operator's method name to the left operand:

| Expression | Method send |
|------------|-------------|
| `a + b` | `a.+(b)` |
| `a - b` | `a.-(b)` |
| `a * b` | `a.*(b)` |
| `a / b` | `a./(b)` |
| `a % b` | `a.%(b)` |
| `a ** b` | `a.**(b)` |
| `a <=> b` | `a.<=>(b)` |
| `a < b`, `a <= b`, `a > b`, `a >= b` | `a.<(b)` and so on, or `a.<=>(b)` compared with 0 when the class has no such method |

`a <=> b` is `nil` for values without an order between them, such as a number and a text or anything and a NaN, and 0 for equal values. Without an order `<`, `<=`, `>` and `>=` are `false`.

Built-in numeric and string types may use optimized primitives that are observationally equivalent to these sends for the operations they implement. Operator methods on core classes are part of the core library, not special forms.

Unary `!` is logical negation of truthiness (or a method where overloaded). Unary minus and other unary operators follow the same object-oriented pattern.

### 4.5.3 Blocks in calls

If a call supplies a block, the callee may `yield` to it zero or more times. Methods defined with `/&` or an explicit block parameter expect such a block. Invoking a method that yields when no block was given is an error.

## 4.6 Control flow semantics

### 4.6.1 Sequencing

A block evaluates its statements in order. The value of the block is the value of its last expression, unless a control transfer exits the block earlier.

### 4.6.2 `if` / `unless`

* `if c` evaluates `c`; if truthy, evaluates the then-branch; otherwise tries each `elsif` in order; if none match, evaluates `else` if present; otherwise the value is `nil`.
* `unless c` is equivalent to `if` with a negated condition.
* Suffix `expr if c` evaluates `c` and, if truthy, evaluates `expr`; otherwise yields `nil` (and does not evaluate `expr`).

### 4.6.3 Loops

* `while c` / `until c` repeatedly evaluate the condition and body while the condition is truthy / falsey, respectively.
* `loop` is `while true`.
* `with x in coll` iterates `coll` (via the collection's iteration protocol, typically `each`), binding `x` on each iteration and running the body.
  In value position, including the final expression of a function, `with` yields the
  last completed body's value, or `nil` if none completed. `next` preserves the prior
  result. A bare `break` exits the whole `with` with `nil`. Comma-separated bindings
  form one loop over a Cartesian product. Separately nested loops have independent results.
* `parallel with x in coll` may execute iterations concurrently; races on shared data are the programmer's responsibility. The implementation **must** document memory and completion guarantees.

`break` terminates the nearest enclosing loop. `next` (and `continue`, where accepted as a synonym) skips to the next iteration. `redo` restarts the current iteration without re-evaluating the iteration step, where supported.

In a block that belongs to a call (`xs.map -> (x) …`), `next v` ends the block with the value `v`, and `break` ends the call itself, however deep below it the block runs. The call's value is then `nil`, or for `each` its receiver. In a lambda, a thread or a goroutine, which belong to no call, `break` ends the lambda like `next`. A block that is kept and called after its call has ended raises an error when it reaches `break` or `return`. `break` takes no value.

A `break` or `next` with neither a loop nor a block around it in the same method is an error.

Suffix `expr while c` repeats evaluation of `expr` while `c` remains truthy.

### 4.6.4 `case`

**Condition `case`** (no subject): each `when` guard is evaluated in order; the body of the first truthy guard runs; else runs the `else` body or yields `nil`.

**Value `case`** (with subject): the subject is evaluated once; each `when` pattern is tested against it (commonly by equality, or by `===`); the first matching arm runs.

`recase` re-enters the nearest enclosing `case` with an optional new subject value, where supported.

### 4.6.5 `begin` / `rescue` / `ensure`

1. Evaluate the `begin` body.
2. If a non-local error is raised, try the `rescue` clauses in source order. A clause with a class (`rescue e: Class`, `rescue Class`) matches only when the error is an instance of that class or a subclass; an untyped clause matches any error, and later clauses are unreachable after it. The first matching clause binds the error (when a name is given) and its body is evaluated. If no clause matches, the error propagates unchanged (step 4).
3. Whether the body completed or was rescued, evaluate `ensure` if present.
4. If the error was not rescued, propagate it after `ensure`.

An `ensure` body also runs when the body is left by `return`, `break` or `next`, including a `return` or `break` in a block that a method further out gave: every `ensure` between the block and the place it leaves to runs, innermost first.

`raise` constructs or re-raises an error and transfers control to the nearest handler.

### 4.6.6 `return` and `yield`

* `return expr` exits the enclosing method (or lambda, according to implementation rules for block returns) with value `expr` (or `nil` if omitted).
* `yield args…` invokes the current block with the given arguments and yields the block's result as the value of the `yield` expression.

## 4.7 Integers and bignums

### 4.7.1 Inline integers

`Integer` is the generic, representation-independent exact-integer family.
`Int` is Tungsten's default implementation, exposed by unannotated literals
and ordinary integer arithmetic. It has two runtime representations:

* inline `Int` is a tagged immediate in the signed 48-bit WValue range;
* `BigInt` is the heap-backed continuation beyond that range.

Both are `Integer`, `Real`, and `Number` values. `BigInt` is also an `Int`, but
it remains a distinct concrete runtime type. Algorithms defined on generic
`Integer` must be representation-independent; `Int` methods may rely on the
default exact-promotion policy, and representation-specific methods must guard
or delegate when a result crosses the inline boundary.

Arithmetic on values that remain inside the inline `Int` range stays on the fast
path.

### 4.7.2 Overflow and BigInt

Values and intermediate results that exceed the inline range become
heap-allocated `BigInt` objects. Exact results that fit the inline range are
canonicalized back to inline `Int`. A conforming implementation **must**:

* accept integer literals of any magnitude permitted by available memory
* produce a mathematically correct integer result for standard arithmetic when using the language's default integer policy, either by promoting to `BigInt` or by an explicitly selected overflow mode

Lexical overflow modes may be selected with scoped forms such as:

* `Math.promote -> …` — promote to `BigInt` on overflow
* `Math.trap -> …` — trap / abort on overflow
* `Math.wrap -> …` — wrap with native modular arithmetic

Tungsten's default `Int` mode is promotion: mixed inline-`Int`/`BigInt`
operations and overflowing inline operations preserve the exact result.
Explicit fixed-width hints such as `## i64` select machine-width behavior for
code that requires it. An implementation with another compilation mode must
make that selection explicit rather than silently changing `Int` semantics.

### 4.7.3 Other numerics

Bare fractional literals are **exact decimals**, not binary floats. Machine floating-point values are written with a leading `~` (for example `~3.14`). Floating-point evaluation is further governed by the math mode in force (precise, strict, or fast); see _Floating-Point Math Modes_.

## 4.8 Boolean operators and short-circuiting

Logical forms that combine conditions **must** short-circuit:

* A conjunction evaluates its right operand only if the left is truthy.
* A disjunction evaluates its right operand only if the left is falsey.

The value of a short-circuit expression is that of the last operand evaluated (not necessarily a boolean), unless a particular operator is defined to coerce to `true` / `false`.

Unary `!` yields `true` when its operand is falsey and `false` when its operand is truthy.

## 4.9 Printing and passthrough

`<< expression` evaluates its operand(s) and writes a textual representation to standard output (one value per line when multiple operands are given). The value of the print expression is implementation-defined (commonly `nil` or the printed value).

A top-level expression that is not a definition is evaluated for its side effects; its value may be discarded, except in a REPL where the implementation typically displays it.

## 4.10 Errors

Errors raised with `raise`, or by the system (type errors, undefined methods, integer division by zero, and so on), propagate until rescued or until they become fatal. Fatal errors terminate the program with a non-zero status unless a rescuable fatal handler is installed (see _Introduction_ for the taxonomy of fatal / rescuable / non-fatal errors).

Dividing an integer by the integer zero, with `/`, `%`, their compound assignments or `divmod`, raises `ZeroDivisionError` at every integer type and in every overflow mode. Dividing a `Float` by zero does not: it gives an infinity or NaN.

A strictly conforming program **must not** rely on the precise text of system error messages.

## 4.11 Concurrency (summary)

The language provides concurrent forms such as `go` (asynchronous execution) and `parallel with`. Scheduling, fairness, and the memory model are implementation-defined in this edition. Programs that share mutable state across concurrent tasks **must** use synchronization appropriate to the implementation.

## 4.12 Undefined behavior

Behavior is undefined when this specification says so, when a **must** / **must not** rule is violated, or when a program depends on unspecified evaluation order beyond the guarantees above. Conforming implementations may diagnose such programs but are not required to.

## 4.13 Cross-references

* Syntax of the constructs above — _Grammar_
* Objects, classes, traits, fields — _Object Model_
* Value bit patterns and the truthiness encoding — [WValue encoding](wvalue_encoding.md), [WValue overview](../WVALUE.md)
* Float contraction and reassociation — _Floating-Point Math Modes_
