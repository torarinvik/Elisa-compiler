; LLVM-level ABI stub for the compiler parity smoke. Both compilers declare an extern that
; returns error[...] with the C ABI's coerced form of its { code: i32, payload: i32 } status:
; one i64 whose low half is the tag code and whose high half is the payload. Return tag 2
; (SecondError.Missing) with payload 41.
define i64 @external_probe(ptr %out_value, i64 %code) {
entry:
  store i64 0, ptr %out_value, align 8
  %payload = shl i64 41, 32
  %status = or i64 %payload, 2
  ret i64 %status
}
