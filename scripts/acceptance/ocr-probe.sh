#!/bin/bash
set -eo pipefail
o=$(mktemp -d)
trap 'rm -rf "$o"' EXIT
{
cat <<'SWIFT'
import Foundation
import ImageIO
import CoreGraphics
import CoreText
import VisionKit
import Vision
import CoreML
import UniformTypeIdentifiers
func require(_ x:Bool) throws { if !x { throw CocoaError(.coderValueNotFound) } }
func require<T>(_ x:T?) throws -> T {
 guard let x else { throw CocoaError(.coderValueNotFound) }
 return x
}
@main struct Probe {
static func main() async throws {
 var failed = false
 print("supported",ImageAnalyzer.isSupported,ImageAnalyzer.supportedTextRecognitionLanguages)
 for (key,lines,font) in [("english", ["INVOICE 4287","Nearpane LOCAL TEXT"],"Helvetica"),("mixed",["截图文字 4287","本机识别 ABC"],"PingFangSC-Regular"),("blank",[],"Helvetica")]{
  let bytes = try fixture(lines,font:font)
  let source=try require(CGImageSourceCreateWithData(bytes as CFData,nil))
  let image=try require(CGImageSourceCreateImageAtIndex(source,0,nil))
  let pixels=try require(image.dataProvider?.data) as Data
  let dark=stride(from:0,to:pixels.count,by:image.bitsPerPixel/8).filter{ pixels[$0] < 80 }.count
  print(key,"pixels",image.width,image.height,"ink",dark)
  for (name,languages) in [("explicit",["zh-Hans","zh-Hant","en-US"]),("default",[]),("englishOnly",["en-US"]),("explicitAgain",["zh-Hans","zh-Hant","en-US"])]{
   var config = ImageAnalyzer.Configuration([.text])
   if !languages.isEmpty { config.locales=languages }
   let started=ContinuousClock.now
   do {
    let a=try await ImageAnalyzer().analyze(image,orientation:.up,configuration:config)
    print(key,name,started.duration(to:.now),"results",a.hasResults(for:.text),"length",a.transcript.count,"complete",lines.allSatisfy{a.transcript.localizedCaseInsensitiveContains($0)})
    if name=="explicit" { if lines.isEmpty != a.transcript.isEmpty || !lines.allSatisfy({a.transcript.localizedCaseInsensitiveContains($0)}) { failed=true } }
   } catch {
    if name=="explicit" { failed=true }; print(key,name,"error",(error as NSError).domain,(error as NSError).code)
   }
  }
  for mode in ["v2", "v2cpu", "v3cpu", "v2en"] {
    let req=VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.revision = mode.hasPrefix("v2") ? VNRecognizeTextRequestRevision2 : VNRecognizeTextRequestRevision3
    if mode.hasSuffix("cpu"), let device = MLComputeDevice.allComputeDevices.first(where:{ if case .cpu = $0 { return true };return false }) {
       req.setComputeDevice(device, for: .main)
    }
    req.usesLanguageCorrection=false
    req.automaticallyDetectsLanguage=false
    let started=ContinuousClock.now
    do {
     let supported=try req.supportedRecognitionLanguages()
     let languages=["zh-Hans","zh-Hant","en-US"].filter{supported.contains($0)}
     req.recognitionLanguages=mode=="v2en" ? ["en-US","zh-Hans","zh-Hant"] : languages
     try VNImageRequestHandler(cgImage:image,options:[:]).perform([req])
     let text=(req.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
     print(key,mode,languages,text.debugDescription,started.duration(to:.now),"length",text.count,"complete",lines.isEmpty ? text.isEmpty : lines.allSatisfy{text.localizedCaseInsensitiveContains($0)})
    }catch {print(key,mode,"error",(error as NSError).domain,(error as NSError).code)}
  }
 }
 if failed { exit(1) }
}
SWIFT
sed -n '/static func fixture(_ lines:/,$p' Tests/NearpaneTrayTests/ScreenshotTextRecognitionTests.swift |sed 's/#require(/require(/g'
} >"$o/Probe.swift"
xcrun swiftc -swift-version 6 -parse-as-library "$o/Probe.swift" -o "$o/Probe"
if [ "$1" = run ]; then "$o/Probe"; fi
