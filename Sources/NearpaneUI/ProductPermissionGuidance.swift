import SwiftUI

/// Mount inside the existing management window. No second Settings window,
/// blocking startup wizard, global feature lock or module-specific consent copy.
public struct ProductPermissionGuidance: View {
    private let permissions: ProductPermissions
    private let maximumHeight: CGFloat
    public init(permissions: ProductPermissions, maximumHeight: CGFloat = 420) {
        self.permissions = permissions; self.maximumHeight = maximumHeight
    }

    public var body: some View {
        if permissions.isGuidancePresented {
            let missing = permissions.guidanceRequirements
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(missing.count == 1 ? (missing.first?.guidanceTitle ?? "允许需要的系统权限") : "允许需要的系统权限")
                        .font(.headline)
                    Spacer()
                    Button("稍后") { permissions.dismissGuidance() }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityIdentifier("product-permission-guidance-close")
                }.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                Text("可以先用其他功能。授权后，Nearpane 会自动更新状态。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(missing) { requirement in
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
                                    Button(permissions.authorizationActionTitle(for: requirement.id)) {
                                        Task { await permissions.authorize(requirement.id) }
                                    }.controlSize(.small)
                                }
                            }
                        }
                    }.padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
                .accessibilityIdentifier("product-permission-guidance-list")
            }
            .scrollIndicators(.never)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: min(maximumHeight, 120 + CGFloat(missing.count) * 66), alignment: .top)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.08), lineWidth: 1) }
            .shadow(color: .black.opacity(0.14), radius: 18, y: 8)
        }
    }
}

/// Keeps the Settings page's existing minimum size intact. The optional guide
/// fits inside that same window; its close action stays outside the scroll area.
public struct ProductPermissionGuidanceOverlay: ViewModifier {
    private let permissions: ProductPermissions?
    public init(permissions: ProductPermissions?) { self.permissions = permissions }

    public func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let permissions, permissions.isGuidancePresented {
                GeometryReader { available in
                    ProductPermissionGuidance(permissions: permissions,
                        maximumHeight: max(0, min(available.size.height - 40, 420)))
                        .frame(width: max(0, min(available.size.width - 40, 560)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 20)
                }
            }
        }
    }
}
