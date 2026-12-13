import Foundation
import CryptoKit

/// One-time import of data written by the previous React Native build of WASL.
/// React Native's AsyncStorage on iOS keeps a `manifest.json` (small values inline,
/// larger ones in files named by the MD5 of the key) in `RCTAsyncLocalStorage_V1`.
enum LegacyStorage {
  static func read(prefix: String) -> [String: String] {
    let fm = FileManager.default
    let bundleId = Bundle.main.bundleIdentifier ?? "app.wasl"
    var roots: [URL] = []
    if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
      roots.append(support.appendingPathComponent(bundleId).appendingPathComponent("RCTAsyncLocalStorage_V1"))
    }
    if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
      roots.append(docs.appendingPathComponent("RCTAsyncLocalStorage_V1"))
    }
    for root in roots {
      let manifestUrl = root.appendingPathComponent("manifest.json")
      guard let data = try? Data(contentsOf: manifestUrl),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
      var out: [String: String] = [:]
      for (key, value) in obj where key.hasPrefix(prefix) {
        if let s = value as? String {
          out[key] = s
        } else if value is NSNull {
          let digest = Insecure.MD5.hash(data: Data(key.utf8))
          let name = digest.map { String(format: "%02x", $0) }.joined()
          if let d = try? Data(contentsOf: root.appendingPathComponent(name)), let s = String(data: d, encoding: .utf8) {
            out[key] = s
          }
        }
      }
      if !out.isEmpty { return out }
    }
    return [:]
  }
}
