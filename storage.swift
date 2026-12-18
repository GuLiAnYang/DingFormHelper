import Cocoa

func encodeLine(_ v: String) -> String {
  let s = String(decoding: try! JSONEncoder().encode(v), as: UTF8.self)
  return String(s.dropFirst().dropLast()).replacingOccurrences(of: "\\/", with: "/")
}
func decodeLine(_ s: String) -> String {
  (try? JSONDecoder().decode(String.self, from: Data(("\"" + s + "\"").utf8))) ?? s
}
enum LocalTemplates {
  static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/local.dingformhelper.community", isDirectory: true)
  static let file = folder.appendingPathComponent("templates.json")
  static func load() -> [Template]? {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    guard let bytes = try? Data(contentsOf: file),
      let items = try? JSONDecoder().decode([Template].self, from: bytes)
    else { return nil }
    return items
  }
  static func save(_ items: [Template]) -> Bool {
    do {
      let fm = FileManager.default
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let attrs = try fm.attributesOfItem(atPath: folder.path)
      guard attrs[.type] as? FileAttributeType == .typeDirectory,
        attrs[.ownerAccountID] as? UInt32 == getuid()
      else { return false }
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
      let tmp = folder.appendingPathComponent(UUID().uuidString)
      let bytes = try JSONEncoder().encode(items)
      guard fm.createFile(atPath: tmp.path, contents: bytes, attributes: [.posixPermissions: 0o600])
      else { return false }
      defer { if fm.fileExists(atPath: tmp.path) { try? fm.removeItem(at: tmp) } }
      guard rename(tmp.path, file.path) == 0 else { return false }
      return load() == items
    } catch { return false }
  }
}
