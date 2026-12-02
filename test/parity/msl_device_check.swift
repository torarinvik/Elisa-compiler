import Foundation
import Metal

// Compiles the Metal source file named on the command line on this machine's
// GPU and prints its kernels' names. Exits with status 2 where there is no GPU.
// With a second argument `run`, it also runs the smoke fixture's kernel `relax`
// on one threadgroup and checks that every thread sees the sum of all shares.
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
if CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "run" {
    // Each value becomes the square root of itself times the rate and one half, so 4 becomes 1.
    let threads = 64
    let pipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: "relax")!)
    let values = device.makeBuffer(bytes: [Float](repeating: 4, count: threads), length: threads * 4)!
    let totals = device.makeBuffer(length: threads * 4)!
    var plan: (UInt32, UInt32, Float) = (UInt32(threads), 1, 1)
    let commands = device.makeCommandQueue()!.makeCommandBuffer()!
    let encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    encoder.setBuffer(values, offset: 0, index: 0)
    encoder.setBuffer(totals, offset: 0, index: 1)
    encoder.setBytes(&plan, length: 12, index: 2)
    encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    let seen = totals.contents().bindMemory(to: Float.self, capacity: threads)
    for thread in 0..<threads where seen[thread] != Float(threads) {
        print("thread \(thread) saw \(seen[thread]), not \(threads)")
        exit(1)
    }
    print("every thread saw the block's sum")
}
