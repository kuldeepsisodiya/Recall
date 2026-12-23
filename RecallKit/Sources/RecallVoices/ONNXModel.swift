import CRecallONNX
import Foundation
import RecallAudio

struct Tensor {
    enum Values { case float([Float]); case int64([Int64]) }
    var values: Values
    var shape: [Int]

    init(_ values: [Float], _ shape: [Int]) { self.values = .float(values); self.shape = shape }
    init(_ values: [Int64], _ shape: [Int]) { self.values = .int64(values); self.shape = shape }

    var floats: [Float] { if case .float(let values) = values { values } else { [] } }

    fileprivate var elementCount: Int {
        switch values { case .float(let values): values.count; case .int64(let values): values.count }
    }
}

final class ONNXModel {
    private let handle: OpaquePointer

    init(_ file: URL, threads: Int32) throws {
        var message = [CChar](repeating: 0, count: 512)
        guard let handle = recall_onnx_open(file.path, threads, &message, message.count) else { throw SpeechError.voiceUnavailable }
        self.handle = handle
    }

    deinit { recall_onnx_close(handle) }

    func run(_ inputs: [String: Tensor], output name: String) throws -> Tensor {
        // Copies keep every pointer valid for the whole call.
        var allocations: [UnsafeMutableRawPointer] = []
        defer { allocations.forEach { $0.deallocate() } }
        func copy<T>(_ values: [T]) -> (UnsafeMutableRawPointer, Int) {
            let size = values.count * MemoryLayout<T>.stride
            let memory = UnsafeMutableRawPointer.allocate(byteCount: max(size, 1), alignment: 16)
            values.withUnsafeBytes { if let base = $0.baseAddress { memory.copyMemory(from: base, byteCount: size) } }
            allocations.append(memory)
            return (memory, size)
        }
        let cInputs = try inputs.map { name, tensor in
            guard tensor.shape.reduce(1, *) == tensor.elementCount else { throw SpeechError.synthesisFailed }
            let (nameMemory, _) = copy(Array(name.utf8CString))
            let (shape, _) = copy(tensor.shape.map(Int64.init))
            let (data, size, isInteger) = switch tensor.values {
            case .float(let values): { let (data, size) = copy(values); return (data, size, Int32(0)) }()
            case .int64(let values): { let (data, size) = copy(values); return (data, size, Int32(1)) }()
            }
            return RecallONNXInput(
                name: UnsafePointer(nameMemory.assumingMemoryBound(to: CChar.self)), isInt64: isInteger, data: UnsafeRawPointer(data),
                byteCount: size, shape: UnsafePointer(shape.assumingMemoryBound(to: Int64.self)), rank: tensor.shape.count)
        }
        var output = RecallONNXOutput()
        var message = [CChar](repeating: 0, count: 512)
        guard recall_onnx_run(handle, cInputs, cInputs.count, name, &output, &message, message.count) == 0 else {
            throw SpeechError.synthesisFailed
        }
        defer { recall_onnx_free_output(&output) }
        let values = Array(UnsafeBufferPointer(start: output.data, count: output.count))
        let shape = withUnsafeBytes(of: output.shape) { Array($0.bindMemory(to: Int64.self).prefix(output.rank)).map(Int.init) }
        return Tensor(values, shape)
    }
}
