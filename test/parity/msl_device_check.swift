import Foundation
import Metal

// Compiles the Metal source file named on the command line on this machine's
// GPU and prints its kernels' names. Exits with status 2 where there is no GPU.
guard let device = MTLCreateSystemDefaultDevice() else { exit(2) }
let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
do {
    let library = try device.makeLibrary(source: source, options: nil)
    print(library.functionNames.sorted().joined(separator: " "))
} catch {
    print(String(describing: error).prefix(3000))
    exit(1)
}
