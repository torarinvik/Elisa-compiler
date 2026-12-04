# Compiler global-operation grants

Commit `f896b894c` ("Grant inferred Global effects at compiler operation sites")
wrote inferred `Global` grants (`Global.Read`, `Global.Write`, or both) at the
compiler's own operations on module-level variables. These files record every
site it granted, measured on commit `71d27b06`.

Each site names the file and line in that commit's tree, the operand, the grant
it received, whether the operand was a bare postfix expression, whether the
line already had a `can` clause, and the kind of site. The paths are those of
commit `71d27b06`; most files have moved since, and `git log --follow` finds
them. No site was left unsupported. Nothing reads these files; they document
the change.

The record is split by source area so each file stays within 600 lines:

| File | Sites |
|---|---|
| [frontend_and_semantic.json](frontend_and_semantic.json) | 119, in `src/lexer`, `src/parser` and `src/semantic` |
| [driver.json](driver.json) | 526, in `src/driver` |
| [backend_1.json](backend_1.json) | 564, in the first half of `src/backend` by file name |
| [backend_2.json](backend_2.json) | 531, in the second half of `src/backend` |

[common-global-operation-grants.json](../common-global-operation-grants.json)
records the same for the sites the standard library shares with the compiler.
