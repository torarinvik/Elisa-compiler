# Repository instructions

- Keep every source file at or below 600 lines. Split larger files by responsibility.
- Organize code into subfolder whenever a folder contains more than 20 files
- Regularly clean up repo to make it look as professional as possible
- Make sure documentation is up to date at all time
- Do not commit temporary scripts or temporary documentation.
- Apply a 5-second wall-clock timeout to every Stage0 or Stage1 compiler rebuild after edits but occasional 60 second time limit runs are allowed for debugging purposes, including rebuilds triggered by scripts and Git hooks. If a rebuild times out, profile and optimize it before retrying under the same limit. Measure incremental rebuilds after edits with existing compiler caches. 
- Cold-cache builds are exempt from the 5-second limit and run under a 300 second guard instead: the first build or seed of a tree, and builds after a toolchain or bootstrap-compiler change or a cleared cache. `scripts/stage1_build_support/stage1_seed_deadline.py` decides which applies to a seed, Elisa-core's `compiler/scripts/rebuild_deadline.py` to a Stage0 build.

* Use expression based style that can be enforced by the compiler such as loop expressions and block expressions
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
