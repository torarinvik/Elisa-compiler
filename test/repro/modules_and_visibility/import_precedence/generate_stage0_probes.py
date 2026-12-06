"""
Write the Stage0 probe programs that settled the import precedence rule into the directory
given as the only argument. Each program puts one name in a different mix of places: the
current module (11), an enclosing module (22), a selective import (33), a wildcard import
(44) and the top level (55), and reads it in a function body, a default argument or a type
position. Its exit code is the value it picked. The minimal cases are kept beside this file
as fixtures; check_import_precedence.sh runs them.
"""
import os,sys,itertools
P=sys.argv[1]
def enum(name,val,extra,indent=""):
    return f"{indent}const enum Mode of i64:\n{indent}    High = {val}\n{indent}    {extra} = {val+100}\n"
def mod(name,val,extra):
    return f"module {name}:\n    public:\n"+enum(name,val,extra,"        ")
# candidates: L local (current module), E enclosing module, S selective, W wildcard, T top level
cases={
 "S_T":"ST","W_T":"WT","S_W":"SW","W_S":"WS","S_W_T":"SWT",
 "L_S_W":"LSW","E_S_W":"ESW","E_S":"ES","E_W":"EW","L_S":"LS","L_W":"LW",
 "nested_S_T":"nST","nested_W_T":"nWT",
}
vals={"L":11,"E":22,"S":33,"W":44,"T":55}
extras={"L":"OnlyL","E":"OnlyE","S":"OnlyS","W":"OnlyW","T":"OnlyT"}
for name,spec in cases.items():
  for ctx in ["body","default","type"]:
    nested = spec.startswith("n"); spec2=spec.lstrip("n")
    src=""
    if "S" in spec2: src+=mod("SelectiveSource",vals["S"],extras["S"])
    if "W" in spec2: src+=mod("WildcardSource",vals["W"],extras["W"])
    if "T" in spec2: src+=enum("",vals["T"],extras["T"])
    inner_in_module = "L" in spec2 or "E" in spec2 or nested
    body_lines=[]
    imports=[]
    for c in spec2:
        if c=="S": imports.append("using SelectiveSource::Mode")
        if c=="W": imports.append("using WildcardSource")
    if ctx=="body": fn="def pick() -> i64:\n    Mode.High.i64()\n"
    elif ctx=="default": fn="def pick(value: i64 = Mode.High.i64()) -> i64:\n    value\n"
    else:
        # type position: each candidate's only-variant shorthand; whichever compiles names the type
        fn=None
    def block(ind, fnsrc):
        return "".join(ind+l+"\n" for l in imports) + "".join(ind+l+"\n" for l in fnsrc.splitlines())
    if ctx=="type":
        outs=[]
        for c in spec2:
            f=f"def pick() -> i64:\n    value: Mode = .{extras[c]}\n    value.i64()\n"
            outs.append((c,f))
    else: outs=[("",fn)]
    for tag,f in outs:
        s=src
        if inner_in_module:
            s+="module Outer:\n"
            if "E" in spec2: s+=enum("",vals["E"],extras["E"],"    ")
            if "L" in spec2:
                s+="    "+"\n    ".join(block("",f).splitlines()).replace("def pick","def pick",1)+"\n" if False else ""
            if "L" in spec2:
                s+=enum("",vals["L"],extras["L"],"    ")
                s+=block("    ",f)
                call="Outer::pick()"
            else:
                s+="    module Inner:\n"+block("        ",f)
                call="Outer::Inner::pick()"
        else:
            s+=block("",f); call="pick()"
        s+=f"def main() -> i32:\n    {call}.i32()\n"
        open(f"{P}/{name}__{ctx}{('_'+tag) if tag else ''}.elisa","w").write(s)
