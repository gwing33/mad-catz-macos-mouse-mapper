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

/// Sets the mapping on every Mad Catz HID service (pass nil to clear it) and
/// returns how many services hidutil updated; 0 means the mouse was not found.
func setMapping(_ preset: KeyPreset?) -> Int {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
    process.arguments = [
        "property",
        "--matching", "{\"VendorID\":0x\(String(madCatzVendorID, radix: 16))}",
        "--set", mappingProperty(preset),
    ]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        print("Could not run hidutil: \(error.localizedDescription)")
        return 0
    }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()

    // hidutil prints one "<registry id> UserKeyMapping ..." row per service.
    return output.split(separator: "\n").filter { line in
        line.contains("UserKeyMapping") && !line.hasPrefix("RegistryID")
    }.count
}

func logLine(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("\(formatter.string(from: Date()))  \(message)")
}

var watchPreset: KeyPreset?
var pendingApply: DispatchWorkItem?

/// The mouse's HID services can register slightly after the device itself
/// appears, so retry briefly when hidutil finds nothing to update.
func applyForWatch(attemptsLeft: Int) {
    let updated = setMapping(watchPreset)
    if updated > 0 {
        logLine("applied '\(watchPreset?.name ?? "")' mapping to \(updated) HID services")
    } else if attemptsLeft > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            applyForWatch(attemptsLeft: attemptsLeft - 1)
        }
    } else {
        logLine("mouse appeared but no HID service accepted the mapping")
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

    let updated = setMapping(preset)
    if updated == 0 {
        print("No Mad Catz HID device found. Is the mouse plugged in?")
        exit(1)
    }
    print("Applied '\(preset.name)' mapping to \(updated) HID services:")
    for (source, target) in zip(mouseKeyUsages, preset.targets) {
        print("  mouse key \(keyboardUsageName(source))  ->  \(targetName(target))")
    }
    exit(0)
}

func runUnmap() -> Never {
    let updated = setMapping(nil)
    if updated == 0 {
        print("No Mad Catz HID device found. Is the mouse plugged in?")
        exit(1)
    }
    print("Cleared the mapping on \(updated) HID services; the buttons send 1-7 again.")
    exit(0)
}
