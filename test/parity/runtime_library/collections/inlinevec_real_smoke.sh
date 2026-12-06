#!/usr/bin/env bash
# Real standard-library InlineVec smoke: compile the actual elisacore_std InlineVec[T, N: usize]
# (a small-buffer vector: N inline slots plus a darray overflow it spills into) through both
# compiler drivers, link, run, and check each program's exit code.
#
# Each case includes the real collections.elisa, so the standard library keeps its own include
# graph and file identity. Its raw atomic `load`/`store` helpers are legal only inside a
# standard-library source file, which is why a program that pastes the library into one file
# is refused by both compilers.
#
# InlineVec needs const generics: `N: usize` is a value type parameter that sizes `T[N]`, is
# read as a value (`vec.len < N`), and is part of each instantiation's name.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/real_std_runtime_cases.sh"
real_std_collections_setup

inline_vec_case() {
    real_std_runtime_case "collections.elisa" "$@" "${link_inputs[@]}"
}

# Stays inline (2 < N = 4): push two and read both back from the fixed T[N] buffer. 40 + 2.
inline_vec_case inline 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        vector: mutable InlineVec[i64, 4] = inline_vec[i64, 4](&arena)
        inline_vec_push[i64, 4](&vector, 40)
        inline_vec_push[i64, 4](&vector, 2)
        return inline_vec_get[i64, 4](&vector, 0) + inline_vec_get[i64, 4](&vector, 1)' 42
# Spills (6 > N = 4): pushes past the inline capacity into the darray overflow, then reads
# across the boundary (index 0 is inline, index 5 spilled). 0 + 50 - 8 = 42.
inline_vec_case spill 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        vector: mutable InlineVec[i64, 4] = inline_vec[i64, 4](&arena)
        for index in 0..<6:
            inline_vec_push[i64, 4](&vector, index * 10)
        return inline_vec_get[i64, 4](&vector, 0) + inline_vec_get[i64, 4](&vector, 5) - 8' 42
# The count reflects every push, inline and spilled: 6 + 36 = 42.
inline_vec_case count 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        vector: mutable InlineVec[i64, 4] = inline_vec[i64, 4](&arena)
        for index in 0..<6:
            inline_vec_push[i64, 4](&vector, index)
        return inline_vec_count[i64, 4](&vector).i64() + 36' 42
# A different N (8) is a different instantiation with its own T[N]; both live in one
# program. 40 + 2 = 42.
inline_vec_case two_capacities 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        small: mutable InlineVec[i64, 4] = inline_vec[i64, 4](&arena)
        large: mutable InlineVec[i64, 8] = inline_vec[i64, 8](&arena)
        inline_vec_push[i64, 4](&small, 40)
        inline_vec_push[i64, 8](&large, 2)
        return inline_vec_get[i64, 4](&small, 0) + inline_vec_get[i64, 8](&large, 0)' 42

real_std_runtime_summary "inlinevec_real_smoke"
