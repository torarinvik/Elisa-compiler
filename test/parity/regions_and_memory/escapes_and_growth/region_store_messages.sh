# Sourced by the smokes that compare what the two compilers say of a store into a region.
#
# Stage0 refuses one such store in up to three sentences: what the value is, that a part of it
# leaves its region, and that the value does. Stage1 keeps the first, which says most.

# errors_of LOG: the errors with the source's path stripped.
errors_of() {
    grep -v 'warning:' "$1" | sed -E 's#^.*\.elisa:##'
}

# stage0_errors_of LOG: the same, without what repeats the refusal of a store at its place.
stage0_errors_of() {
    errors_of "$1" | awk '{
        place = $1
        restates = / is stored into longer-lived region / || /value escapes its inferred region via store /
        if (!(restates && place in seen)) print
        seen[place] = 1
    }'
}
