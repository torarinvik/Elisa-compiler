# Repository instructions

- Keep every source file at or below 600 lines. Split larger files by responsibility.
- Organize code into subfolder whenever a folder contains more than 20 files
- Regularly clean up repo to make it look as professional as possible
- Make sure documentation is up to date at all time
- Do not commit temporary scripts or temporary documentation.
- Apply a 5-second wall-clock timeout to every Stage0 or Stage1 compiler rebuild after edits but occasional 60 second time limit runs are allowed for debugging purposes, including rebuilds triggered by scripts and Git hooks. If a rebuild times out, profile and optimize it before retrying under the same limit. Measure incremental rebuilds after edits with existing compiler caches.
- Cold-cache builds are exempt from the 5-second limit and run under a one-hour guard instead: the first build or seed of a tree, and builds after a toolchain or bootstrap-compiler change or a cleared cache. `scripts/stage1_build_support/stage1_seed_deadline.py` decides which applies to a seed, Elisa-core's `compiler/scripts/rebuild_deadline.py` to a Stage0 build.

* Use expression based style that can be enforced by the compiler such as loop expressions and block expressions
* Use modules including submodules with good public/private hygiene

* Make sure functions are reasonably sized and no larger than necessary
* Keep total amount of struct fields less than 20, split up and prefer composition with more is needed
* Avoid abbreviations, use explicit names eg. instead of mat_expr use matrix_expression.
* Prefer zero overhead threading of mutable datatypes instead of in place mutation of mutable references
  * def foo(an_array: mutable darray[u8]) ->  darray[u8]

* Use block expressions to encapsulate data
