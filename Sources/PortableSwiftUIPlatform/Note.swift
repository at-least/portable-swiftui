import Foundation

/// A line on standard error about something the program goes on without.
func printNote(_ text: String) {
  FileHandle.standardError.write(Data("PortableSwiftUIPlatform: \(text)\n".utf8))
}
