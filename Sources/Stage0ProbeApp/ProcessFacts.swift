import Foundation

#if os(Windows)
  import WinSDK
#endif

#if os(Linux)
  /// The memory of this process that is in RAM.
  func residentBytes() throws -> Int {
    let fields = try String(contentsOfFile: "/proc/self/statm", encoding: .utf8)
      .split(separator: " ")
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

  /// The names of this process's threads, without those that exit. `pthread_join` returns before the kernel has taken
  /// the thread off `/proc/self/task`, so a joined thread may still be listed there, with `PF_EXITING` set since before
  /// the join could return.
  func threadNames() throws -> [String] {
    let exiting: UInt = 0x4  // PF_EXITING, in the flags of /proc/<pid>/task/<tid>/stat.
    return try FileManager.default.contentsOfDirectory(atPath: "/proc/self/task").sorted()
      .compactMap { thread in
        let path = "/proc/self/task/\(thread)/stat"
        let stat: String
        do {
          stat = try String(contentsOfFile: path, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
          return nil
        } catch let error as POSIXError where error.code == .ENOENT || error.code == .ESRCH {
          return nil
        }
        // "<tid> (<name>) <state> <ppid> <pgrp> <session> <tty> <tpgid> <flags> ...", where the name may hold spaces.
        guard let open = stat.firstIndex(of: "("), let close = stat.lastIndex(of: ")") else {
          throw ProbeError(description: "\(path) names no thread: \(stat)")
        }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        guard fields.count > 6, let flags = UInt(fields[6]) else {
          throw ProbeError(description: "\(path) has no flags: \(stat)")
        }
        return flags & exiting == 0 ? String(stat[stat.index(after: open)..<close]) : nil
      }
  }
#elseif os(Windows)
  /// The working set size of this process in bytes.
  func residentBytes() throws -> Int {
    let size = DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size)
    var counters = PROCESS_MEMORY_COUNTERS()
    counters.cb = size
    let ok = withUnsafeMutablePointer(to: &counters) { pointer in
      unsafe K32GetProcessMemoryInfo(GetCurrentProcess(), pointer, size)
    }
    guard ok != false else {
      throw ProbeError(
        description: "K32GetProcessMemoryInfo failed (Win32 error \(GetLastError()))")
    }
    return Int(counters.WorkingSetSize)
  }

  /// Windows does not expose a per-thread voluntary context switch counter without ETW.
  func mainThreadWaits() throws -> Int {
    0
  }

  /// The descriptions of this process's threads, skipping threads that exit or cannot be queried.
  func threadNames() throws -> [String] {
    let processID = GetCurrentProcessId()
    let snapshot = unsafe CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPTHREAD), 0)
    guard let snapshot = unsafe snapshot, unsafe snapshot != INVALID_HANDLE_VALUE else {
      throw ProbeError(
        description: "CreateToolhelp32Snapshot failed (Win32 error \(GetLastError()))")
    }
    defer { unsafe CloseHandle(snapshot) }

    var entry = THREADENTRY32()
    entry.dwSize = DWORD(MemoryLayout<THREADENTRY32>.size)
    var names: [String] = []
    var hasEntry = unsafe Thread32First(snapshot, &entry)
    while hasEntry != false {
      if entry.th32OwnerProcessID == processID,
        let thread = unsafe OpenThread(
          DWORD(THREAD_QUERY_LIMITED_INFORMATION), false, entry.th32ThreadID)
      {
        defer { unsafe CloseHandle(thread) }
        var description: PWSTR?
        let hr = unsafe GetThreadDescription(thread, &description)
        if hr >= 0, let description = unsafe description {
          defer { _ = unsafe LocalFree(HLOCAL(description)) }
          names.append(unsafe String(decodingCString: description, as: UTF16.self))
        }
      }
      entry.dwSize = DWORD(MemoryLayout<THREADENTRY32>.size)
      hasEntry = unsafe Thread32Next(snapshot, &entry)
    }
    return names.sorted()
  }
#endif
