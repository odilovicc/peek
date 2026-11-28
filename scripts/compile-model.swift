// Compiles a Core ML .mlpackage into .mlmodelc without Xcode (coremlc ships only with Xcode).
// Usage: swift scripts/compile-model.swift <in.mlpackage> <out.mlmodelc>
import CoreML
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: compile-model <in.mlpackage> <out.mlmodelc>"); exit(2) }
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
let compiled = try await MLModel.compileModel(at: input)
try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
try FileManager.default.moveItem(at: compiled, to: output)
print("Compiled \(input.lastPathComponent) → \(output.path)")
