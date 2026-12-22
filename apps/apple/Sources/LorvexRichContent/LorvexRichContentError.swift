import Foundation

public enum LorvexRichContentError: Error, LocalizedError {
  case invalidIdentity, unavailable, invalidRequest, invalidAction, saveFailed, saveFirst
  public var errorDescription: String? {
    switch self {
    case .invalidIdentity: copy("This content belongs to another task or reminder.")
    case .unavailable: copy("Rich content editing is unavailable in this view.")
    case .invalidRequest: copy("Provide source and plain_text, or clear:true without content.")
    case .invalidAction: copy("This action is unavailable for this task or reminder.")
    case .saveFailed: copy("Could not save. Your changes are still here; try again.")
    case .saveFirst: copy("Save the content before using its task actions.")
    }
  }
}

private final class RichContentBundleMarker: NSObject {}
let richContentBundle: Bundle = {
  #if SWIFT_PACKAGE
    return .module
  #else
    return Bundle(for: RichContentBundleMarker.self)
  #endif
}()
func copy(_ key: String) -> String {
  richContentBundle.localizedString(forKey: key, value: key, table: "Localizable")
}
