import AVFoundation
import Foundation
let args = CommandLine.arguments
let asset = AVURLAsset(url:URL(fileURLWithPath:args[1]))
let output = URL(fileURLWithPath:args[2])
let task = AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetAppleM4A)!
task.outputURL = output
task.outputFileType = .m4a
func field(_ id: AVMetadataIdentifier,_ value: NSObject & NSCopying,_ type: String) -> AVMetadataItem {
    let item = AVMutableMetadataItem()
    item.identifier = id
    item.dataType = type
    item.value = value
    return item
}
let utf8 = kCMMetadataBaseDataType_UTF8 as String
task.metadata = [
 field(.iTunesMetadataSongName,args[4] as NSString,utf8),
 field(.iTunesMetadataArtist,args[5] as NSString,utf8),
 field(.iTunesMetadataAlbum,args[6] as NSString,utf8),
 field(.iTunesMetadataCoverArt,try Data(contentsOf:URL(fileURLWithPath:args[3])) as NSData,kCMMetadataBaseDataType_PNG as String)
]
let ready = DispatchSemaphore(value:0)
task.exportAsynchronously { ready.signal() }
guard ready.wait(timeout:.now()+60) == .success, task.status == .completed else { fatalError("Audio export failed") }
let result = AVURLAsset(url:output)
for value in args[4...6] {
    precondition(result.metadata.contains { $0.stringValue == value })
}
precondition(result.metadata.contains { $0.dataValue == (try? Data(contentsOf:URL(fileURLWithPath:args[3]))) })
