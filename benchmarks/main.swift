import Foundation
import HTTP1

// Generate a "typical" request.
func typicalRequest() -> [UInt8] {
    Array("GET /index.html HTTP/1.1\r\nHost: example.com\r\nUser-Agent: swift-http1-bench\r\nAccept: text/html\r\nConnection: close\r\n\r\n".utf8)
}

// Generate a typical chunked response body.
func chunkedBody(_ n: Int) -> [UInt8] {
    var out: [UInt8] = []
    for i in 0..<n {
        let chunk = Array("chunk-\(i)-\(String(repeating: "x", count: 64))".utf8)
        let size = Array(String(chunk.count, radix: 16).utf8)
        out.append(contentsOf: size); out.append(contentsOf: "\r\n".utf8); out.append(contentsOf: chunk); out.append(contentsOf: "\r\n".utf8)
    }
    out.append(contentsOf: "0\r\n\r\n".utf8)
    return out
}

func typicalResponseHeaders() -> [UInt8] {
    Array("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)
}

let iterations: Int = ProcessInfo.processInfo.environment["HTTP1_BENCH_ITER"].map { Int($0)! } ?? 1_000_000

let chunkedIterations = iterations / 10

let request = typicalRequest()
let reqBytes = request

let head = typicalResponseHeaders()
let body = chunkedBody(60)
let response = head + body

// --- Parse benchmark ---
let clock = DispatchTime.now()
for _ in 0..<iterations {
    let p = MessageParser(type: .request, options: .strict)
    _ = p.accept(reqBytes)
    _ = p.finish()
}
let parseElapsed = Double(DispatchTime.now().uptimeNanoseconds - clock.uptimeNanoseconds) / 1_000_000_000.0

// --- Serialize benchmark ---
let parser2 = MessageParser(type: .request, options: .strict)
_ = parser2.accept(reqBytes)
_ = parser2.finish()
let msg = parser2.message()

let clock2 = DispatchTime.now()
for _ in 0..<iterations {
    _ = Serializer.serialize(msg)
}
let serializeElapsed = Double(DispatchTime.now().uptimeNanoseconds - clock2.uptimeNanoseconds) / 1_000_000_000.0

// --- Chunked parse benchmark ---
let clock3 = DispatchTime.now()
for _ in 0..<chunkedIterations {
    let p = MessageParser(type: .response, options: .strict)
    _ = p.accept(response)
    _ = p.finish()
}
let chunkedElapsed = Double(DispatchTime.now().uptimeNanoseconds - clock3.uptimeNanoseconds) / 1_000_000_000.0

print("iterations=\(iterations)")
print("request-parse:  \(String(format: "%.0f", Double(iterations)/parseElapsed)) req/s (\(String(format: "%.3f", parseElapsed))s)")
print("request-serialize: \(String(format: "%.0f", Double(iterations)/serializeElapsed)) req/s (\(String(format: "%.3f", serializeElapsed))s)")
print("chunked-parse:  \(String(format: "%.0f", Double(chunkedIterations)/chunkedElapsed)) resp/s (\(String(format: "%.3f", chunkedElapsed))s)")
