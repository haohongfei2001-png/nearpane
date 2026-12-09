// Compile alongside ProductFeedbackSettings.swift and the matching Core/Feedback modules.
// Records the same unavailable-storage input attempt before and after a source change.
// The native window is never ordered on screen; all files and text are synthetic.
import AppKit
import SwiftUI
import RiftletFeedback
import NearpaneCore

@main enum Probe {
 @MainActor static func texts(_ view:NSView) -> [NSTextView] {
  (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { texts($0) }
 }
 @MainActor static func main() async throws {
  _ = NSApplication.shared
  let output=URL(fileURLWithPath:CommandLine.arguments[1])
  let root=output.deletingLastPathComponent().appendingPathComponent("synthetic-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer { try? FileManager.default.removeItem(at:root) }
  let directory=root.appendingPathComponent("feedback")
  try Data("storage-unavailable".utf8).write(to:directory)
  let controller=ProductFeedbackController(directory:directory,appVersion:"0.0.9",networkAllowed:false)
  controller.expanded=true
  await controller.start()
  let host=NSHostingView(rootView:ProductFeedbackSettings(controller:controller).frame(width:600,height:700))
  let window=NSWindow(contentRect:NSRect(x:-3000,y:-3000,width:600,height:700),styleMask:.borderless,backing:.buffered,defer:false)
  window.isReleasedWhenClosed=false
  window.contentView=host
  defer { window.close() }
  for _ in 0..<20 { host.layoutSubtreeIfNeeded(); window.displayIfNeeded(); try await Task.sleep(for:.milliseconds(20)) }
  let failedEditors=texts(host).filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }
  var result:[String:Any]=["visibleWindow":window.isVisible,"failedStoreReady":controller.ready,"failedStoreEditableCount":failedEditors.count]
  if let editor=failedEditors.first {
   editor.insertText("载入前的合成文字",replacementRange:NSRange(location:0,length:0))
   try await Task.sleep(for:.milliseconds(80))
   result["nativeInput"]=editor.string
   result["acceptedInput"]=controller.content.text
  }
  try FileManager.default.removeItem(at:directory)
  let seed=try FeedbackStore(directory:directory)
  var saved=ProductFeedbackContent();saved.text="原先保存的草稿"
  try await seed.saveDraft(.init(kind:.problem,text:saved.body(systemVersion:"27"),revision:7))
  try await seed.closeForTesting(clean:true)
  await controller.start()
  for _ in 0..<20 { host.layoutSubtreeIfNeeded(); window.displayIfNeeded(); try await Task.sleep(for:.milliseconds(20)) }
  result["repairedStoreReady"]=controller.ready
  result["restoredDraft"]=controller.content.text
  result["readyEditableCount"]=texts(host).filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }.count
  if let editor=texts(host).first(where: { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }) {
   result["restoredNativeText"]=editor.string
   editor.insertText("继续编辑",replacementRange:NSRange(location:(editor.string as NSString).length,length:0))
   try await Task.sleep(for:.milliseconds(80))
   result["editedDraft"]=controller.content.text
  }
  controller.expanded=false
  result["normalSave"]=await controller.prepareForTermination()
  result["noNetworkTransport"] = !controller.networkAllowed
  try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:output)
 }
}
