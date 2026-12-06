import SwiftUI

/// Mount inside the existing management window. No second Settings window,
/// blocking startup wizard, global feature lock or module-specific consent copy.
public struct ProductPermissionGuidance: View {
    private let permissions: ProductPermissions
    public init(permissions: ProductPermissions) { self.permissions = permissions }

    public var body: some View {
        if permissions.isGuidancePresented {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("允许需要的系统权限").font(.headline)
                    Spacer()
                    Button("稍后") { permissions.dismissGuidance() }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Text("授权后会自动更新状态；暂不授权也可以继续使用其他功能。")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(permissions.guidanceRequirements) { requirement in
                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(requirement.title).font(.callout.weight(.medium))
                            Text(requirement.purpose).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        let state = permissions.state(for: requirement.id)
                        if permissions.requesting.contains(requirement.id) {
                            ProgressView().controlSize(.small)
                        } else if state == .unavailable || state == .targetNotRunning {
                            Text(state.label).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button(state == .denied ? "打开系统设置" : "允许…") {
                                Task { await permissions.authorize(requirement.id) }
                            }.controlSize(.small)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityIdentifier("product-permission-guidance")
        }
    }
}
