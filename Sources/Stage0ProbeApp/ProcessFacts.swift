import Foundation

/// The memory of this process that is in RAM.
func residentBytes() throws -> Int {
  let fields = try String(contentsOfFile: "/proc/self/statm", encoding: .utf8).split(separator: " ")
  guard fields.count > 1, let pages = Int(fields[1]) else {
    throw ProbeError(description: "/proc/self/statm has no second number: \(fields)")
  }
  return pages * Int(sysconf(Int32(_SC_PAGESIZE)))
}

/// How often the main thread, whose id on Linux is the process's, went to sleep since it began.
func mainThreadWaits() throws -> Int {
  let path = "/proc/self/task/\(getpid())/status"
  let status = try String(contentsOfFile: path, encoding: .utf8)
  let line = status.split(separator: "\n").first { $0.hasPrefix("voluntary_ctxt_switches:") }
  guard let count = line?.split(whereSeparator: \.isWhitespace).last.flatMap({ Int($0) }) else {
    throw ProbeError(description: "\(path) has no voluntary_ctxt_switches")
  }
  return count
}

/// The names of this process's threads, skipping any thread that exits between listing and reading.
func threadNames() throws -> [String] {
  try FileManager.default.contentsOfDirectory(atPath: "/proc/self/task").sorted().compactMap {
    thread in
    do {
      let name = try String(contentsOfFile: "/proc/self/task/\(thread)/comm", encoding: .utf8)
      return name.trimmingCharacters(in: .newlines)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch let error as POSIXError where error.code == .ENOENT {
      return nil
    }
  }
}
