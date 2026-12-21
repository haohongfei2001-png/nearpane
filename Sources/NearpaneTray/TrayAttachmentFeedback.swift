import Foundation
import RiftletCore

enum AttachmentAccessPrompt {
    static func afterGrant(item: String) -> String {
        "浏览器已授权。请回到目标草稿，再点一次\(item)。"
    }
}

/// User-facing acknowledgement of a completed browser input, distinct from a
/// confirmed new attachment or remote upload. This projection never changes
/// the persisted receipt, authorizes a retry, or consumes an original image.
enum ProductAttachmentPresentation {
    static let submitted = "已提交附加，请在草稿中查看。"

    static func inputSubmitted(record: AssetRecord, operation: TransferOperation?,
                               receipt: TransferReceipt?) -> Bool {
        guard let operation, let receipt,
              operation.phase == .unknown, record.status == .unknown,
              record.activeOperationID == operation.id, operation.assetID == record.id,
              receipt.operationID == operation.id, receipt.assetID == record.id,
              receipt.attempt == operation.attempt, receipt.target == operation.target,
              receipt.assetSHA256 == record.image.sha256,
              receipt.outcome == .inputTriggered, receipt.belongsToOriginalDraft,
              !receipt.hasError, !receipt.safeToRetry, !receipt.positiveReady,
              receipt.originalCardFailureInvocationID == nil else { return false }
        return true
    }
}

extension TrayOwner {
    /// Read the last explicitly selected screenshot, including a row swallowed at START.
    /// The persisted UI cursor only selects a receipt to display. It never feeds transfer.select.
    func feedback(for assetID: UUID, live: Bool) async throws -> String? {
        guard let asset = try await store.asset(id: assetID),
              let active = asset.activeOperationID, let op = try await store.operation(id: active),
              op.assetID == asset.id else { return nil }
        let prefix = ""
        let receipt = try await store.receipt(for: op.id)
        let start = try await store.uploadStartReceipt(for: op.id)
        let state = HistoryAttachmentState(record: asset, operation: op, receipt: receipt, startReceipt: start)
        if state == .originalCardFailed {
            return prefix + "原草稿中的附件显示失败，请核对原图。"
        }
        if state == .checkDraft { return prefix + "暂未确认结果，可查看草稿或再次点击。" }
        if state == .handedOff { return prefix + "已交给草稿，请在草稿中查看。" }
        if state == .needsReview,
           ProductAttachmentPresentation.inputSubmitted(record: asset, operation: op, receipt: receipt) {
            return prefix + ProductAttachmentPresentation.submitted
        }
        switch op.phase {
        case .succeeded:
            guard let receipt, asset.status == .used,
                  receipt.outcome == .verifiedReady, receipt.operationID == op.id, receipt.assetID == asset.id,
                  receipt.attempt == op.attempt, receipt.target == op.target, receipt.assetSHA256 == asset.image.sha256,
                  receiptPolicy.allowsConsumption(receipt: receipt, asset: asset.image, mode: await store.mode)
            else { return prefix + "暂未确认附加结果，请查看草稿。" }
            return prefix + "已附加到草稿。"
        case .failed:
            return prefix + "这次未能附加，可直接重试。"
        case .compensated, .unknown:
            return prefix + "暂未确认结果，可查看草稿或再次点击。"
        case .prepared, .dispatchIntent, .inputTriggered, .attachmentPresent:
            return prefix + (live ? "正在处理附件…" : "上次附加尚未确认，请查看草稿。")
        }
    }
}
