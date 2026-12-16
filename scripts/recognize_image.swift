// Offline OCR of one explicitly supplied local picture, without screen or clipboard access.
import Foundation
import Vision
import ImageIO

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let args = CommandLine.arguments
guard args.count == 2 else { fail("请选择一张本机聊天截图。") }
let url = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey]),
      info.isRegularFile == true, info.volumeIsLocal == true,
      let input = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(input, 0, nil) else {
    fail("无法读取本机图片。")
}
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
request.usesLanguageCorrection = false
do {
    try VNImageRequestHandler(cgImage: image).perform([request])
} catch {
    fail("本机 Vision 文字识别失败。")
}
let observations = (request.results ?? []).sorted { a, b in
    if a.boundingBox.maxY == b.boundingBox.maxY { return a.boundingBox.minX < b.boundingBox.minX }
    return a.boundingBox.maxY > b.boundingBox.maxY
}
let texts = observations.compactMap { $0.topCandidates(1).first?.string }
guard !texts.isEmpty else { fail("图片中未识别出文字。", code: 1) }
let result = try JSONEncoder().encode(texts)
FileHandle.standardOutput.write(result)
