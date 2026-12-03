import Foundation
import Metal

// Compiles the Metal source file named on the command line on this machine's
// GPU and prints its kernels' names. Exits with status 2 where there is no GPU.
// A second argument names a smoke fixture's kernel to run on one threadgroup:
// `relax` checks that every thread sees the sum of all shares, and `scale`
// that every thread takes the step of its place.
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

// Runs `kernel` on one threadgroup with `first` at buffer 0, then `second` or the bytes of `plan`.
func launch(_ kernel: String, _ first: MTLBuffer, _ second: MTLBuffer?, _ plan: [UInt8]) {
    let pipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: kernel)!)
    let commands = device.makeCommandQueue()!.makeCommandBuffer()!
    let encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    encoder.setBuffer(first, offset: 0, index: 0)
    if let second = second { encoder.setBuffer(second, offset: 0, index: 1) }
    encoder.setBytes(plan, length: plan.count, index: second == nil ? 1 : 2)
    encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
}

// The bytes of a struct of 32-bit fields.
func bytes(_ integers: [UInt32], _ rate: Float) -> [UInt8] {
    (integers + [rate.bitPattern]).flatMap { field in withUnsafeBytes(of: field) { Array($0) } }
}

let kernel = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
if kernel == "relax" {
    // Each value becomes the square root of itself times the rate and one half, so 4 becomes 1.
    let values = device.makeBuffer(bytes: [Float](repeating: 4, count: threads), length: threads * 4)!
    let totals = device.makeBuffer(length: threads * 4)!
    launch(kernel, values, totals, bytes([UInt32(threads), 1], 1))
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
    launch(kernel, values, nil, bytes([UInt32(inside), 0], 1))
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
