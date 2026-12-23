# Repository instructions

Read and apply the [Elisa language design principles](DESIGN_PRINCIPLES.md)
when changing the language, compiler, runtime or standard library.

- Keep every source file at or below 600 lines. Split larger files by responsibility.
- Organize code into subfolder whenever a folder contains more than 20 files
- Regularly clean up repo to make it look as professional as possible
- Make sure documentation is up to date at all time
- Do not commit temporary scripts or temporary documentation.
- Apply a 5-second wall-clock timeout to every Stage0 or Stage1 compiler rebuild after edits but occasional 60 second time limit runs are allowed for debugging purposes, including rebuilds triggered by scripts and Git hooks. If a rebuild times out, profile and optimize it before retrying under the same limit. Measure incremental rebuilds after edits with existing compiler caches. 
- Cold-cache builds are exempt from the 5-second limit and run under a 300 second guard instead: the first build or seed of a tree, and builds after a toolchain or bootstrap-compiler change or a cleared cache. `scripts/stage1_build_support/stage1_seed_deadline.py` decides which applies to a seed, Elisa-core's `compiler/scripts/rebuild_deadline.py` to a Stage0 build.
- All documentation should strive to be as easy to understand as possible for people that are unfamiliar with the codebase and domain

* Use expression based style that can be enforced by the compiler such as loop expressions and block expressions, first use comprehensions like array comprehensions(or any other collection comprehension eg. dict comprehension) or fold comprehension if it evaluates to a single value. When they aren't flexible enough use expression based loops that return a value for both while loops and for loops. If none of them makes sense because of practical reasons a loop that returns void is fine, but you should have a good reason to do so.

* Fill the elements of an array or view with one store into a slice (`output[0:places.len] <- places`, `output[:] <- [place * 2 for place in places]`), not with a loop that stores at an index, wherever the store is the better form: for copies, conversions, clearing, arithmetic on each element and updates in place. Keep the loop where it carries a value from one element to the next, fills several arrays in one pass, leaves elements out or stops early. Elisa-core does not know these stores, so files that it compiles too keep the loop.

* When every branch updates the same binding, write one assignment with a multiline `if` expression on the right. Each branch yields the value or threads the binding through its final call. Include `elif` branches.
* Use modules including submodules with good public/private hygiene

* Make sure functions are reasonably sized and no larger than necessary
* Keep total amount of struct fields less than 20, split up and prefer composition when more is needed, ideally keep structs to 10 or less, however if performance and data layouts benefits from larger structs, sensible use of tuples  or struct composition is a good idea.
* Avoid abbreviations, use explicit names eg. instead of mat_expr use matrix_expression.
* Use # for single line comments and """ for multi line comments
* Use refinement types and dafny style contracts on all code unless they obviously have no use for it.
* Make all code as readable as possible, the code should be easy for people to understand that have no knowledge of the codebase or what the code does
* Prefer reusable refinement types rather than anonymous refinement types unless they are only to be used once.
* * Prefer zero overhead threading of mutable datatypes instead of of mutable references ´´´elisa
  
    def foo(an_array: mutable darray[u8]) ->  darray[u8]: ...
  
    foobar:  mutable darray[u8] = ...
  
    foobar <- foo(foobar)
  
    ´´´elisa
  
* Use block assignments to encapsulate data at ALL times unless a good reason to do so

* Make variables local to blocks unless there is a good reason to not do it.

* Use the -Wnever-leak=strict compiler flag with block assignments. Instead of wrapping code in region blocks when it evaluates to void, use a wildcard assignment. Region blocks are used only when needed for ownership reasons. ```elisa

  _ =

  ​	foo = 25

  ​	print(foo) ´´´elisa

* Use implicit return for last expressions in functions

* Use implicit return for last expressions in functions

* Always use views rather than pointers unless you have a valid reason to use pointers instead

* Use Elisa's typestate feature whenever it can help to increase correctness.

* Consider carefully whether variables or fields should be individual, tuples, or structs.

* Use enums, const modules and algebraic data types with payloads to make the code safer, more organized and easier to reason about as long as it's zero overhead and doesn't decrease performance.

* If you find yourself using ad-hoc methods or workarounds, implement a new language feature into the Elisa compiler.

* Never "work around" a compiler bug, always fix the Elisa compiler first.

* Never create a function in order to avoid creating a block assignment.

* Whenever the Elisa standard library is lacking features, extend it

* Is any Elisa language feature is half-baked, incomplete or would benefit from increased expressiveness work on the compiler to fix it.

* The Elisa compiler has built in Protocols aka traits to handle basic needs, but whenever there's something lacking consider adding a new built in Protocol.

* Use Elisa error unions for error handling
