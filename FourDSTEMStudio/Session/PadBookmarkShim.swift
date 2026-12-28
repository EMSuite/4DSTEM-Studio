#if !os(macOS)
import Foundation

/// Throwaway (experiment): iPadOS has no security-scoped option; a plain bookmark of a picked file keeps its access there.
extension URL.BookmarkCreationOptions {
    nonisolated static var withSecurityScope: Self { [] }
    nonisolated static var securityScopeAllowOnlyReadAccess: Self { [] }
}
extension URL.BookmarkResolutionOptions {
    nonisolated static var withSecurityScope: Self { [] }
}
#endif
