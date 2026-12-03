import Foundation
import Metal

// Compiles the Metal source file named on the command line on this machine's
// GPU and prints its kernels' names. Exits with status 2 where there is no GPU.
// A second argument names a smoke fixture's kernel to run on one threadgroup:
// `relax` checks that every thread sees the sum of all shares, `scale` that
// every thread takes the step of its place, `ahead_chunks` and `ahead_steps`
// that the fixed-array scans of fixtures/gpu/fixed_array_local and
// fixed_array_returned leave every value of the tape they should, and
// `zeroed_scan` that fixtures/gpu/zeroed_values finds every `zeroed` value zero.
guard let device = MTLCreateSystemDefaultDevice() else { exit(2) }
let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let library: MTLLibrary
do {
    library = try device.makeLibrary(source: source, options: nil)
    print(library.functionNames.sorted().joined(separator: " "))
} catch {
    print(String(describing: error).prefix(3000))
    exit(1)
}
let threads = 64

// Runs `kernel` on one threadgroup with `buffers` bound first, then each of `constants` as bytes.
func launch(_ kernel: String, _ buffers: [MTLBuffer], _ constants: [[UInt8]]) {
    let pipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: kernel)!)
    let commands = device.makeCommandQueue()!.makeCommandBuffer()!
    let encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    for (position, buffer) in buffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: position) }
    for (position, constant) in constants.enumerated() { encoder.setBytes(constant, length: constant.count, index: buffers.count + position) }
    encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
}

// The bytes of a struct of 32-bit fields.
func bytes(_ integers: [UInt32], _ rate: Float) -> [UInt8] {
    (integers + [rate.bitPattern]).flatMap { field in withUnsafeBytes(of: field) { Array($0) } }
}

// The bytes of one 32-bit integer.
func word(_ value: UInt32) -> [UInt8] {
    withUnsafeBytes(of: value) { Array($0) }
}

let kernel = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
if kernel == "relax" {
    // Each value becomes the square root of itself times the rate and one half, so 4 becomes 1.
    let values = device.makeBuffer(bytes: [Float](repeating: 4, count: threads), length: threads * 4)!
    let totals = device.makeBuffer(length: threads * 4)!
    launch(kernel, [values, totals], [bytes([UInt32(threads), 1], 1)])
    let seen = totals.contents().bindMemory(to: Float.self, capacity: threads)
    for thread in 0..<threads where seen[thread] != Float(threads) {
        print("thread \(thread) saw \(seen[thread]), not \(threads)")
        exit(1)
    }
    print("every thread saw the block's sum")
}
if kernel == "scale" {
    // The plan damps its rate of 1 to one half and covers the first 48 of the 64 values of 4.
    let inside = 48
    let values = device.makeBuffer(bytes: [Float](repeating: 4, count: threads), length: threads * 4)!
    launch(kernel, [values], [bytes([UInt32(inside), 0], 1)])
    let seen = values.contents().bindMemory(to: Float.self, capacity: threads)
    for thread in 0..<threads {
        let wanted: Float = thread >= inside ? -4 : thread == 0 ? 4 : thread < 3 ? 2 : thread < 8 ? 1 : thread % 2 == 0 ? 2 : 4
        if seen[thread] != wanted {
            print("thread \(thread) left \(seen[thread]), not \(wanted)")
            exit(1)
        }
    }
    print("every thread took the step of its place")
}
if kernel == "ahead_chunks" || kernel == "ahead_steps" {
    // Each thread scans its own line, the tape's values `threads` apart from its place: its sum
    // moves a quarter of the way to each value and leaves its square in the value's place.
    // `ahead_chunks` passes 3 chunks of 8 steps, `ahead_steps` 21 steps, which end inside a chunk.
    let steps = kernel == "ahead_chunks" ? 24 : 21
    let passed = UInt32(kernel == "ahead_chunks" ? 3 : 21)
    let initial = (0..<(threads * steps)).map { Float(($0 * 7) % 13) - 6 }
    let tape = device.makeBuffer(bytes: initial, length: initial.count * 4)!
    launch("ahead_scan", [tape], [word(UInt32(threads)), word(passed)])
    let seen = tape.contents().bindMemory(to: Float.self, capacity: initial.count)
    for line in 0..<threads {
        var sum: Float = 0
        for step in 0..<steps {
            let place = line + step * threads
            sum = sum + 0.25 * (initial[place] - sum)
            let wanted = sum * sum
            if abs(seen[place] - wanted) > 1e-4 * max(1, abs(wanted)) {
                print("line \(line) step \(step) left \(seen[place]), not \(wanted)")
                exit(1)
            }
        }
    }
    print("every line was scanned")
}
if kernel == "zeroed_scan" {
    // Each thread sums the first three rows of its line with values set to `zeroed`, into the fourth row.
    let rows = 3
    let initial = (0..<(threads * (rows + 1))).map { $0 < threads * rows ? Float(($0 * 5) % 11) + 1 : -1 }
    let tape = device.makeBuffer(bytes: initial, length: initial.count * 4)!
    launch(kernel, [tape], [word(UInt32(threads))])
    let seen = tape.contents().bindMemory(to: Float.self, capacity: initial.count)
    for line in 0..<threads {
        let wanted = (0..<rows).reduce(Float(0)) { $0 + initial[line + $1 * threads] }
        if seen[line + rows * threads] != wanted {
            print("line \(line) summed \(seen[line + rows * threads]), not \(wanted)")
            exit(1)
        }
    }
    print("every zeroed value was zero")
}
