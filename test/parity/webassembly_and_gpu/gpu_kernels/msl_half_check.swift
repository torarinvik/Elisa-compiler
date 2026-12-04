import Foundation
import Metal

// Runs the half-precision fixture's kernels, test/repro/code_generation/gpu_and_host_targets/gpu_half_kernel.elisa,
// from the Metal source file named on the command line on this machine's GPU.
// `narrow` must round each single-precision value to the nearest f16, ties to
// even, and `widen` must multiply each f16 by the f16 nearest a tenth, round the
// product to an f16 once, and widen it. Exits with status 2 where there is no
// GPU and with status 1 on any wrong value.
guard let device = MTLCreateSystemDefaultDevice() else { exit(2) }
let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let library: MTLLibrary
do {
    library = try device.makeLibrary(source: source, options: nil)
} catch {
    print(String(describing: error).prefix(3000))
    exit(1)
}
let queue = device.makeCommandQueue()!

// Runs `kernel` once on a threadgroup of 64 threads, with `bind` setting its buffers.
func run(_ kernel: String, _ bind: (MTLComputeCommandEncoder) -> Void) {
    let pipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: kernel)!)
    let commands = queue.makeCommandBuffer()!
    let encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    bind(encoder)
    encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
}

// Each value with the bits of the f16 nearest it: the largest f16, the infinity
// past it, a value too small for any f16, a subnormal, and two ties to even.
let narrowed: [(Float, UInt16)] = [
    (1.0, 0x3C00), (65504, 0x7BFF), (70000, 0x7C00), (-70000, 0xFC00), (1e-8, 0x0000),
    (-0.5, 0xB800), (0.1, 0x2E66), (1e-7, 0x0002), (2049, 0x6800), (2051, 0x6802),
]
let sources = device.makeBuffer(bytes: narrowed.map { $0.0 }, length: narrowed.count * 4)!
let halves = device.makeBuffer(length: narrowed.count * 2)!
var count = UInt32(narrowed.count)
var scale: Float = 1
run("narrow") { encoder in
    encoder.setBuffer(sources, offset: 0, index: 0)
    encoder.setBuffer(halves, offset: 0, index: 1)
    encoder.setBytes(&count, length: 4, index: 2)
    encoder.setBytes(&scale, length: 4, index: 3)
}
let written = halves.contents().bindMemory(to: UInt16.self, capacity: narrowed.count)
for (position, (value, bits)) in narrowed.enumerated() where written[position] != bits {
    print("narrow: \(value) became 0x\(String(written[position], radix: 16)), not 0x\(String(bits, radix: 16))")
    exit(1)
}
print("every value narrowed to the nearest f16")

// 3 times the f16 nearest a tenth lies halfway between two f16 values and rounds to
// the even one; a float tenth would give the other.
let inputs: [Float16] = [1, 0.5, 3, -2, 1000, 0.0999755859375, 65504, 0]
let factor: Float16 = 2
let tenth = Float16(0.1)
let stored = device.makeBuffer(bytes: inputs.map { $0.bitPattern }, length: inputs.count * 2)!
let widened = device.makeBuffer(length: inputs.count * 4)!
var plan: (UInt32, UInt16, UInt16) = (UInt32(inputs.count), factor.bitPattern, 0)
run("widen") { encoder in
    encoder.setBuffer(stored, offset: 0, index: 0)
    encoder.setBuffer(widened, offset: 0, index: 1)
    encoder.setBytes(&plan, length: 8, index: 2)
}
let results = widened.contents().bindMemory(to: Float.self, capacity: inputs.count)
for (position, input) in inputs.enumerated() {
    let expected = Float(input * tenth) * Float(factor)
    if results[position] != expected {
        print("widen: \(input) became \(results[position]), not \(expected)")
        exit(1)
    }
}
print("every value widened from one f16 product")
