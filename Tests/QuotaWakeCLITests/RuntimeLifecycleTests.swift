import Foundation
import XCTest
@testable import QuotaWakeCLI
@testable import QuotaWakeCore

final class RuntimeLifecycleTests: XCTestCase {
    func testRegisteredLaunchAgentWithoutLivePIDIsStopped() throws {
        let f = try RuntimeFixture(); defer { f.cleanup() }
        let manager = f.manager(output: "state = waiting\nlast exit code = 1\n")
        try f.writeDefinition(manager)
        XCTAssertEqual(try manager.status().state, .stopped)
        let stale = f.manager(output: "state = running\npid = 41\n", alive: false)
        XCTAssertEqual(try stale.status().state, .stopped)
    }

    func testLaunchAgentCarriesStateRootAndIsolatesCustomRoots() throws {
        let f = try RuntimeFixture(); defer { f.cleanup() }
        let manager = f.manager(output: "state = running\npid = 41\n")
        XCTAssertEqual(try manager.install().state, .running)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: manager.definitionURL), format: nil) as? [String: Any])
        let env = try XCTUnwrap(plist["EnvironmentVariables"] as? [String: String])
        XCTAssertEqual(env["QUOTAWAKE_HOME"], f.paths.applicationSupportDirectory.path)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [f.binary.path, "daemon"])
        let other = PlatformServiceManager(executableURL: f.binary, paths: QuotaWakePaths(applicationSupportDirectory: f.root.appendingPathComponent("other")), homeDirectory: f.root)
        XCTAssertNotEqual(manager.serviceIdentifier, other.serviceIdentifier)
    }

    func testServiceRefusesBuildOrTemporaryExecutableBeforeRegistration() throws {
        let f = try RuntimeFixture(); defer { f.cleanup() }
        let manager = PlatformServiceManager(executableURL: f.binary, paths: f.paths, homeDirectory: f.root,
            platform: .macOS, commandRunner: { _, _ in XCTFail("must not run launchctl"); return ServiceCommandResult(exitCode: 0) })
        XCTAssertThrowsError(try manager.install())
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.definitionURL.path))
    }

    func testDaemonLeaseIsAtomicAndDoesNotTrustStalePIDText() throws {
        let f = try RuntimeFixture(); defer { f.cleanup() }
        try f.paths.createDirectories()
        try "999999\n".write(to: f.paths.daemonPIDFile, atomically: true, encoding: .utf8)
        let first = DaemonLease(pidFile: f.paths.daemonPIDFile)
        let second = DaemonLease(pidFile: f.paths.daemonPIDFile)
        try first.acquire()
        XCTAssertThrowsError(try second.acquire())
        first.release()
        try second.acquire()
        second.release()
    }

    func testKernelLockRejectsAnotherProcessAndRecoversAfterRelease() throws {
        #if !os(Windows)
        let f = try RuntimeFixture(); defer { f.cleanup() }
        let file = f.root.appendingPathComponent("operation.lock")
        let lock = ProcessFileLock(file: file)
        XCTAssertTrue(try lock.acquire())
        func probe() throws -> Int32 {
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", "-c", "import fcntl,sys\nf=open(sys.argv[1],'a')\ntry: fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)\nexcept BlockingIOError: sys.exit(2)", file.path]
            try process.run(); process.waitUntilExit(); return process.terminationStatus
        }
        XCTAssertEqual(try probe(), 2)
        lock.release()
        XCTAssertEqual(try probe(), 0)
        #endif
    }

    func testDoctorSeparatesConfiguredCLIFromRunningAutomation() throws {
        let f = try RuntimeFixture(); defer { f.cleanup() }
        var settings = AppSettings.default
        settings.firstRunCompleted = true; settings.tools.codex.enabled = false
        settings.tools.claude.manualPath = f.binary.path
        try SettingsStore(paths: f.paths).save(settings)
        let context = QuotaWakeCLIContext(paths: f.paths,
            serviceStatus: { BackgroundServiceSnapshot(platform: "test", state: .notInstalled, definitionPath: nil) }, activityStatus: { .active })
        let result = try context.doctor()
        XCTAssertTrue(result.configurationReady)
        XCTAssertFalse(result.ready)
        XCTAssertEqual(result.serviceState, "not_installed")
        XCTAssertEqual(result.authentication, "not_checked")
    }

    func testInstallUpgradeRollbackAndUninstallKeepUserData() throws {
        let f = try RuntimeFixture(); defer { f.cleanup() }
        try f.paths.createDirectories()
        let note = f.paths.logsDirectory.appendingPathComponent("keep.txt")
        try "owner data".write(to: note, atomically: true, encoding: .utf8)
        let installer = CLIInstallation(prefix: f.root.appendingPathComponent("install"), paths: f.paths,
            verify: { try String(contentsOf: $0, encoding: .utf8) },
            manager: { binary in f.manager(executable: binary, output: "state = waiting\n") })
        try "0.0.1".write(to: f.binary, atomically: true, encoding: .utf8)
        _ = try installer.install(from: f.binary)
        try "0.0.2".write(to: f.binary, atomically: true, encoding: .utf8)
        _ = try installer.install(from: f.binary, upgrading: true)
        XCTAssertEqual(try String(contentsOf: installer.executableURL, encoding: .utf8), "0.0.2")
        _ = try installer.rollback()
        XCTAssertEqual(try String(contentsOf: installer.executableURL, encoding: .utf8), "0.0.1")
        _ = try installer.uninstall()
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.executableURL.path))
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "owner data")
    }
}

private final class RuntimeFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaWakeRuntime-\(UUID().uuidString)")
    let paths: QuotaWakePaths
    let binary: URL
    init() throws {
        paths = QuotaWakePaths(applicationSupportDirectory: root.appendingPathComponent("state"))
        binary = root.appendingPathComponent("bin/claude")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\nprintf 'fixture\\n'\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    }
    func manager(executable: URL? = nil, output: String, alive: Bool = true) -> PlatformServiceManager {
        PlatformServiceManager(executableURL: executable ?? binary, paths: paths, homeDirectory: root, platform: .macOS,
            allowTransientExecutable: true, commandRunner: { _, args in
                ServiceCommandResult(exitCode: 0, output: args.first == "print" ? output : "")
            }, processAlive: { _ in alive })
    }
    func writeDefinition(_ manager: PlatformServiceManager) throws {
        try FileManager.default.createDirectory(at: manager.definitionURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: manager.definitionURL)
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}
