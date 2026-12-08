import Foundation
import IOKit
import IOKit.hid

// Remaps the number keys the mouse sends for its extra buttons to keys a split
// keyboard does not have, using the per-device `UserKeyMapping` property that
// macOS provides through `hidutil`. Only keys coming from the mouse change;
// the real keyboard's number row is untouched.
//
// The mapping lives in the HID event system, not in the mouse, so it is lost
// when the mouse is unplugged or the Mac restarts. `--watch` reapplies it.

/// Keyboard usages the mouse sends out of the box: top-row 1 through 7.
let mouseKeyUsages = Array(0x1E...0x24)

/// hidutil identifies a key as (usage page << 32) | usage.
func hidutilCode(page: Int, usage: Int) -> Int {
    page << 32 | usage
}

func keyboardKey(_ usage: Int) -> Int {
    hidutilCode(page: kHIDPage_KeyboardOrKeypad, usage: usage)
}

/// Apple's vendor-defined Mission Control key ("Expose All"), the one Apple
/// keyboards send from F3. macOS acts on it without any shortcut configured.
let missionControlKey = hidutilCode(page: 0xFF01, usage: 0x10)

struct KeyPreset {
    let name: String
    /// One hidutil code per entry in `mouseKeyUsages`.
    let targets: [Int]
}

// Only F14...F19 are usable: macOS takes a screenshot on F13 (it treats it as
// Print Screen) with no setting to turn that off, and F20 types a U+0010 (DLE)
// control character into text editors. The seventh button opens Mission
// Control instead.
let keyPresets = [
    KeyPreset(name: "f14", targets: (0x69...0x6E).map(keyboardKey) + [missionControlKey]),
    KeyPreset(name: "numpad", targets: (0x59...0x5F).map(keyboardKey)),  // Keypad 1...7
]

func targetName(_ code: Int) -> String {
    code == missionControlKey ? "Mission Control" : keyboardUsageName(code & 0xFFFF_FFFF)
}

func mappingProperty(_ preset: KeyPreset?) -> String {
    let entries = zip(mouseKeyUsages, preset?.targets ?? []).map { source, target in
        "{\"HIDKeyboardModifierMappingSrc\":0x\(String(keyboardKey(source), radix: 16)),"
            + "\"HIDKeyboardModifierMappingDst\":0x\(String(target, radix: 16))}"
    }
    return "{\"UserKeyMapping\":[\(entries.joined(separator: ","))]}"
}

/// Runs hidutil and returns its standard output, or nil if it could not be run.
func runHidutil(_ arguments: [String]) -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        print("Could not run hidutil: \(error.localizedDescription)")
        return nil
    }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return output
}

/// Sets the mapping on every Mad Catz HID service (pass nil to clear it) and
/// returns the registry IDs of the services hidutil updated; empty means the
/// mouse was not found.
func setMapping(_ preset: KeyPreset?) -> [UInt64] {
    let output = runHidutil([
        "property",
        "--matching", "{\"VendorID\":0x\(String(madCatzVendorID, radix: 16))}",
        "--set", mappingProperty(preset),
    ])

    // hidutil prints one "<registry id> UserKeyMapping ..." row per service.
    return String(decoding: output ?? Data(), as: UTF8.self)
        .split(separator: "\n")
        .filter { $0.contains("UserKeyMapping") }
        .compactMap { line in line.split(separator: " ").first.flatMap { UInt64($0, radix: 16) } }
}

/// How many key mappings each service's keyboard filter is really using, by
/// registry ID. Reading the property back is not enough: macOS can store the
/// mapping on a service while its keyboard filter keeps an empty one, and the
/// buttons then still send 1-7. Returns nil if hidutil's dump cannot be read.
func activeMappingCounts() -> [UInt64: Int]? {
    guard let output = runHidutil(["dump", "services"]),
        let plist = try? PropertyListSerialization.propertyList(from: output, format: nil),
        let records = (plist as? [String: Any])?["ServiceRecords"] as? [[String: Any]]
    else { return nil }

    var counts: [UInt64: Int] = [:]
    for record in records {
        guard let registryID = (record["IORegistryEntryID"] as? NSNumber)?.uint64Value,
            let filters = record["ServiceFilterDebug"] as? [[String: Any]]
        else { continue }
        for filter in filters {
            if let mapping = (filter["plugin"] as? [String: Any])?["UserKeyMapping"] as? [Any] {
                counts[registryID] = mapping.count
            }
        }
    }
    return counts
}

enum ApplyOutcome {
    /// No Mad Catz HID service was found.
    case notFound
    /// The keyboard filters of this many services are using the mapping.
    case active(Int)
    /// The mapping was set on this many services but could not be checked.
    case unverified(Int)
    /// macOS stored the mapping but the keyboard filters are not using it.
    case inactive
}

/// Sets the mapping and confirms the keyboard filters picked it up. When they
/// have not, clearing the mapping and setting it again has made it take.
func applyMapping(_ preset: KeyPreset) -> ApplyOutcome {
    for _ in 1...3 {
        let serviceIDs = setMapping(preset)
        if serviceIDs.isEmpty { return .notFound }

        Thread.sleep(forTimeInterval: 0.3)
        guard let counts = activeMappingCounts() else { return .unverified(serviceIDs.count) }
        let filterCounts = serviceIDs.compactMap { counts[$0] }
        if filterCounts.isEmpty { return .unverified(serviceIDs.count) }
        if filterCounts.allSatisfy({ $0 == preset.targets.count }) { return .active(serviceIDs.count) }

        _ = setMapping(nil)
        Thread.sleep(forTimeInterval: 0.3)
    }
    return .inactive
}

func logLine(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("\(formatter.string(from: Date()))  \(message)")
}

var watchPreset: KeyPreset?
var pendingApply: DispatchWorkItem?

/// The mouse's HID services can register slightly after the device itself
/// appears, so retry briefly when the mapping does not take.
func applyForWatch(attemptsLeft: Int) {
    guard let preset = watchPreset else { return }
    let outcome = applyMapping(preset)
    switch outcome {
    case .active(let count):
        logLine("applied '\(preset.name)' mapping to \(count) HID services, confirmed in effect")
    case .unverified(let count):
        logLine("set '\(preset.name)' mapping on \(count) HID services, could not confirm it is in effect")
    case .notFound, .inactive:
        if attemptsLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                applyForWatch(attemptsLeft: attemptsLeft - 1)
            }
        } else if case .inactive = outcome {
            logLine("macOS stored the '\(preset.name)' mapping but is not using it")
        } else {
            logLine("mouse appeared but no HID service accepted the mapping")
        }
    }
}

let deviceAttachedCallback: IOHIDDeviceCallback = { _, _, _, _ in
    // One mouse shows up as four HID devices; coalesce them into one apply.
    pendingApply?.cancel()
    let work = DispatchWorkItem { applyForWatch(attemptsLeft: 5) }
    pendingApply = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
}

func runRemap(_ arguments: [String]) -> Never {
    var preset = keyPresets[0]
    if let index = arguments.firstIndex(of: "--keys") {
        let name = index + 1 < arguments.count ? arguments[index + 1] : ""
        guard let chosen = keyPresets.first(where: { $0.name == name }) else {
            print("Unknown --keys value '\(name)'. Choices: \(keyPresets.map(\.name).joined(separator: ", "))")
            exit(64)
        }
        preset = chosen
    }

    if arguments.contains("--watch") {
        watchPreset = preset
        logLine("watching for Mad Catz devices, preset '\(preset.name)'")
        // The manager is never opened, so this needs no Input Monitoring permission.
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: madCatzVendorID] as CFDictionary)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, deviceAttachedCallback, nil)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        CFRunLoopRun()
        exit(0)
    }

    switch applyMapping(preset) {
    case .notFound:
        print("No Mad Catz HID device found. Is the mouse plugged in?")
        exit(1)
    case .inactive:
        print("macOS stored the '\(preset.name)' mapping but is not using it, so the buttons")
        print("still send 1-7. Unplug the mouse, plug it back in and run this again.")
        exit(1)
    case .unverified(let count):
        print("Set '\(preset.name)' mapping on \(count) HID services (could not confirm it is in effect):")
    case .active(let count):
        print("Applied '\(preset.name)' mapping to \(count) HID services, confirmed in effect:")
    }
    for (source, target) in zip(mouseKeyUsages, preset.targets) {
        print("  mouse key \(keyboardUsageName(source))  ->  \(targetName(target))")
    }
    exit(0)
}

func runUnmap() -> Never {
    let updated = setMapping(nil)
    if updated.isEmpty {
        print("No Mad Catz HID device found. Is the mouse plugged in?")
        exit(1)
    }
    print("Cleared the mapping on \(updated.count) HID services; the buttons send 1-7 again.")
    exit(0)
}
