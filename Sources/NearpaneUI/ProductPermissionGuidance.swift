import NearpaneCore
import SwiftUI

/// Mount inside the existing management window. No second Settings window,
/// blocking startup wizard, global feature lock or module-specific consent copy.
public struct ProductPermissionGuidance: View {
    @Environment(\.panelGlass) private var glass
    private let permissions: ProductPermissions
    private let maximumHeight: CGFloat
    public init(permissions: ProductPermissions, maximumHeight: CGFloat = 420) {
        self.permissions = permissions; self.maximumHeight = maximumHeight
    }

    public var body: some View {
        if permissions.isGuidancePresented {
            let missing = permissions.guidanceRequirements
            let needsCheck = missing.contains { permissions.needsSettingsCheck($0.id) }
            let issueRows = missing.filter { permissions.openingIssue(for: $0.id) != nil }.count
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(missing.count == 1 ? (missing.first?.guidanceTitle ?? "允许需要的系统权限") : "允许需要的系统权限")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button { permissions.dismissGuidance() } label: {
                        Text("稍后").padding(.horizontal, 6).frame(minHeight: 28)
                    }
                    .buttonStyle(PreferenceActionStyle()).foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("product-permission-guidance-close")
                }.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                if needsCheck {
                    Text("若系统开关已打开，请退出并重新打开当前版本。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(missing) { requirement in
                            HStack(alignment: .center, spacing: 16) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(requirement.title).font(.callout.weight(.medium))
                                    Text(requirement.purpose).font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let issue = permissions.openingIssue(for: requirement.id) {
                                        Text(issue).font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 8)
                                let state = permissions.state(for: requirement.id)
                                if permissions.requesting.contains(requirement.id) {
                                    ProgressView().controlSize(.small)
                                } else if state == .unavailable || state == .targetNotRunning {
                                    Text(state.label).font(.caption).foregroundStyle(.secondary).fixedSize()
                                } else {
                                    Button(permissions.authorizationActionTitle(for: requirement.id)) {
                                        permissions.beginAuthorization(requirement.id)
                                    }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.regular).fixedSize()
                                        .accessibilityLabel(requirement.title + "，" + permissions.authorizationActionTitle(for: requirement.id))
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
            .frame(height: min(maximumHeight, (needsCheck ? 112 : 84) + CGFloat(missing.count) * 62
                + CGFloat(issueRows) * 20), alignment: .top)
            .background { SurfaceGlass(settings: glass) }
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
                        .frame(width: max(0, min(available.size.width - 40, 460)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 20)
                }
            }
        }
    }
}
