import Cocoa
import FlutterMacOS
import Darwin

@main
class AppDelegate: FlutterAppDelegate {
  private var singleInstanceFD: Int32 = -1

  override func applicationWillFinishLaunching(_ notification: Notification) {
    // 先处理 LaunchServices 的多开:同一 Bundle ID 已存在时激活旧窗口,
    // 新进程直接退出;这样从 Xcode、DMG、Applications 打开也只会留一个。
    let bundleID = Bundle.main.bundleIdentifier ?? "dev.littlelaw.littlelaw"
    let others = NSRunningApplication.runningApplications(
      withBundleIdentifier: bundleID
    ).filter { $0.processIdentifier != getpid() }
    if let existing = others.first {
      existing.activate(options: [.activateAllWindows])
      NSApplication.shared.terminate(nil)
      return
    }

    // 文件锁兜底:命令行直接启动同一二进制时不经过 LaunchServices。
    let dir = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first!
      .appendingPathComponent("dev.littlelaw.littlelaw", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let lockPath = dir.appendingPathComponent("single-instance.lock").path
    let fd = open(lockPath, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
    if fd >= 0 {
      if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        close(fd)
        NSApplication.shared.terminate(nil)
        return
      }
      singleInstanceFD = fd
    }
  }

  override func applicationWillTerminate(_ notification: Notification) {
    if singleInstanceFD >= 0 {
      flock(singleInstanceFD, LOCK_UN)
      close(singleInstanceFD)
      singleInstanceFD = -1
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
