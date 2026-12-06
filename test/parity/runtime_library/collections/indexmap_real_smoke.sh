#!/usr/bin/env bash
# Real standard-library IndexMap smoke: compile the actual elisacore_std IndexMap[K, T] (an
# insertion-ordered map: a darray of entries plus a dict[K, usize] index) through both
# compiler drivers, link, run, and check each program's exit code.
#
# Each case includes the real collections.elisa, so the standard library keeps its own include
# graph and file identity. Its raw atomic `load`/`store` helpers are legal only inside a
# standard-library source file, which is why a program that pastes the library into one file
# is refused by both compilers.
#
# IndexMap exercises match on an optional, `in owner:` over a borrowed arena, darray
# `.reserve()`, a bare `get`, optional-reference indexing, explicit-generic try-else
# (`try arena_dict_put[K, V](...) else null`), and auto-addressing a struct field passed to a
# `mutable T&` parameter.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/real_std_runtime_cases.sh"
real_std_collections_setup

index_map_case() {
    real_std_runtime_case "collections.elisa" "$@" "${link_inputs[@]}"
}

# Put two keys, then get them back: 40 + 2. Exercises the constructor, put and get.
index_map_case put_get 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        map: mutable IndexMap[i64, i64] = index_map_new[i64, i64](&arena)
        _ = index_map_put[i64, i64](&map, 1, 40)
        _ = index_map_put[i64, i64](&map, 2, 2)
        total: mutable i64 = 0
        if index_map_get[i64, i64](&map, 1) is first:
            total <- total + first
        if index_map_get[i64, i64](&map, 2) is second:
            total <- total + second
        return total' 42
# Overwrite an existing key: the second put replaces the value.
index_map_case overwrite 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        map: mutable IndexMap[i64, i64] = index_map_new[i64, i64](&arena)
        _ = index_map_put[i64, i64](&map, 5, 10)
        _ = index_map_put[i64, i64](&map, 5, 42)
        if index_map_get[i64, i64](&map, 5) is value:
            return value
        return 0' 42
# A missing key reads as null.
index_map_case missing 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        map: mutable IndexMap[i64, i64] = index_map_new[i64, i64](&arena)
        _ = index_map_put[i64, i64](&map, 1, 7)
        return 42 if index_map_get[i64, i64](&map, 99) == null else 0' 42
# The count reflects distinct inserts: putting an existing key again does not grow it.
index_map_case count 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        map: mutable IndexMap[i64, i64] = index_map_new[i64, i64](&arena)
        _ = index_map_put[i64, i64](&map, 1, 1)
        _ = index_map_put[i64, i64](&map, 2, 2)
        _ = index_map_put[i64, i64](&map, 3, 3)
        _ = index_map_put[i64, i64](&map, 1, 9)
        return index_map_count[i64, i64](&map).i64() + 39' 42
# Many inserts make the backing dict grow and rehash; every key still reads back.
index_map_case grow 'def main() -> i64:
    can Abort.Panic, Atomics{Exchange,Load,Store}, Global{Read,Write}, Memory.Allocate, Unsafe{Alias,PointerCast,RawExtern}:
        arena: mutable Arena = zeroed
        map: mutable IndexMap[i64, i64] = index_map_new[i64, i64](&arena)
        for key in 1..<20:
            _ = index_map_put[i64, i64](&map, key, key * 2)
        total: i64 = for key in 1..<20 |sum: mutable i64 = 0| -> sum:
            if index_map_get[i64, i64](&map, key) is value:
                sum <- sum + value
        return total - 338' 42

real_std_runtime_summary "indexmap_real_smoke"
