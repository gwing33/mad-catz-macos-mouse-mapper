import Foundation
import IOKit
import IOKit.hid

// Prints every HID input event the mouse sends, tagged by the interface it
// came from, so each physical button can be matched to the usage it emits.

var sniffShowAll = false
var lastVendorReport: [UInt8] = []

func intProperty(_ device: IOHIDDevice, _ key: String) -> Int {
    (IOHIDDeviceGetProperty(device, key as CFString) as? Int) ?? 0
}

func isMouseInterface(_ device: IOHIDDevice) -> Bool {
    intProperty(device, kIOHIDPrimaryUsagePageKey) == kHIDPage_GenericDesktop
        && intProperty(device, kIOHIDPrimaryUsageKey) == kHIDUsage_GD_Mouse
}

/// The mouse exposes four HID interfaces; two of them are keyboards that only
/// differ in report size, so that is used to tell them apart.
func interfaceLabel(_ device: IOHIDDevice) -> String {
    let page = intProperty(device, kIOHIDPrimaryUsagePageKey)
    let usage = intProperty(device, kIOHIDPrimaryUsageKey)
    let maxInput = intProperty(device, kIOHIDMaxInputReportSizeKey)
    switch (page, usage) {
    case (kHIDPage_GenericDesktop, kHIDUsage_GD_Mouse):
        return "mouse"
    case (kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard):
        return maxInput == 8 ? "kbd-boot" : "kbd-nkro"
    case (kHIDPage_GenericDesktop, kHIDUsage_GD_SystemControl):
        return "control"
    default:
        return String(format: "%02X:%02X", page, usage)
    }
}

func keyboardUsageName(_ usage: Int) -> String {
    switch usage {
    case 0x04...0x1D:
        return String(UnicodeScalar(UInt8(usage - 0x04) + 97))
    case 0x1E...0x26:
        return "\(usage - 0x1D)"
    case 0x27: return "0"
    case 0x28: return "Return"
    case 0x29: return "Escape"
    case 0x2A: return "Backspace"
    case 0x2B: return "Tab"
    case 0x2C: return "Space"
    case 0x2D: return "-"
    case 0x2E: return "="
    case 0x3A...0x45:
        return "F\(usage - 0x39)"
    case 0x49: return "Insert"
    case 0x4A: return "Home"
    case 0x4B: return "PageUp"
    case 0x4C: return "Delete"
    case 0x4D: return "End"
    case 0x4E: return "PageDown"
    case 0x4F: return "Right"
    case 0x50: return "Left"
    case 0x51: return "Down"
    case 0x52: return "Up"
    case 0x59...0x61:
        return "Keypad \(usage - 0x58)"
    case 0x62: return "Keypad 0"
    case 0x68...0x73:
        return "F\(usage - 0x5B)"
    case 0xE0: return "LeftControl"
    case 0xE1: return "LeftShift"
    case 0xE2: return "LeftOption"
    case 0xE3: return "LeftCommand"
    case 0xE4: return "RightControl"
    case 0xE5: return "RightShift"
    case 0xE6: return "RightOption"
    case 0xE7: return "RightCommand"
    default:
        return String(format: "key 0x%02X", usage)
    }
}

func usageName(page: Int, usage: Int) -> String {
    switch page {
    case kHIDPage_KeyboardOrKeypad:
        return keyboardUsageName(usage)
    case kHIDPage_Button:
        return "button \(usage)"
    case kHIDPage_GenericDesktop:
        switch usage {
        case kHIDUsage_GD_X: return "X"
        case kHIDUsage_GD_Y: return "Y"
        case kHIDUsage_GD_Wheel: return "wheel"
        default: return String(format: "desktop 0x%02X", usage)
        }
    case kHIDPage_Consumer:
        return usage == 0x238 ? "horizontal wheel" : String(format: "consumer 0x%04X", usage)
    default:
        return String(format: "vendor/other 0x%04X", usage)
    }
}

func uptimeStamp() -> String {
    String(format: "%10.3f", ProcessInfo.processInfo.systemUptime)
}

let sniffValueCallback: IOHIDValueCallback = { _, _, _, value in
    let element = IOHIDValueGetElement(value)
    let device = IOHIDElementGetDevice(element)
    let page = Int(IOHIDElementGetUsagePage(element))
    let usage = Int(IOHIDElementGetUsage(element))

    // Key-array elements report a placeholder usage when no key is selected.
    if usage == 0xFFFF_FFFF || (page == kHIDPage_KeyboardOrKeypad && usage < 0x04) { return }
    let isMotion = page == kHIDPage_GenericDesktop
        && (usage == kHIDUsage_GD_X || usage == kHIDUsage_GD_Y)
    if isMotion && !sniffShowAll { return }

    // Every pointer-motion report also carries both wheel fields, which are
    // zero unless a wheel actually moved.
    let isWheel = (page == kHIDPage_GenericDesktop && usage == kHIDUsage_GD_Wheel)
        || (page == kHIDPage_Consumer && usage == 0x238)
    if isWheel && IOHIDValueGetIntegerValue(value) == 0 && !sniffShowAll { return }

    let label = interfaceLabel(device).padding(toLength: 8, withPad: " ", startingAt: 0)
    let name = usageName(page: page, usage: usage)
    print(String(
        format: "%@  %@  page 0x%02X usage 0x%02X  value %-4d  %@",
        uptimeStamp(), label, page, usage, IOHIDValueGetIntegerValue(value), name
    ))
}

let sniffReportCallback: IOHIDReportCallback = { _, _, sender, _, reportID, report, length in
    guard let sender else { return }
    let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    if isMouseInterface(device) && !sniffShowAll { return }

    let reportBytes = Array(UnsafeBufferPointer(start: report, count: length))

    // The control interface repeats the same report 3 every two seconds, so
    // only print it when its contents change.
    if reportID == 3 && !sniffShowAll {
        if reportBytes == lastVendorReport { return }
        lastVendorReport = reportBytes
    }

    let bytes = reportBytes
        .map { String(format: "%02X", $0) }
        .joined(separator: " ")
    let label = interfaceLabel(device).padding(toLength: 8, withPad: " ", startingAt: 0)
    print("\(uptimeStamp())  \(label)  raw (id \(reportID)): \(bytes)")
}

func runSniffer(_ arguments: [String]) -> Never {
    sniffShowAll = arguments.contains("--all")
    var runSeconds: Double? = nil
    if let index = arguments.firstIndex(of: "--seconds"), index + 1 < arguments.count {
        runSeconds = Double(arguments[index + 1])
    }

    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: madCatzVendorID] as CFDictionary)
    IOHIDManagerRegisterInputValueCallback(manager, sniffValueCallback, nil)
    IOHIDManagerRegisterInputReportCallback(manager, sniffReportCallback, nil)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

    let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    if openResult != kIOReturnSuccess {
        print(String(format: "Could not open the HID devices (IOReturn 0x%08X).", UInt32(bitPattern: openResult)))
        if openResult == kIOReturnNotPermitted {
            print("Grant Input Monitoring to the app running this command (System Settings >")
            print("Privacy & Security > Input Monitoring), then restart that app and try again.")
        }
        exit(1)
    }

    let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
    if devices.isEmpty {
        print("No Mad Catz HID device found. Is the mouse plugged in?")
        exit(1)
    }

    for device in devices.sorted(by: { interfaceLabel($0) < interfaceLabel($1) }) {
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "?"
        print(String(
            format: "listening: %@  %@  (product 0x%04X, usage %02X:%02X, max input %d bytes)",
            interfaceLabel(device).padding(toLength: 8, withPad: " ", startingAt: 0),
            product,
            intProperty(device, kIOHIDProductIDKey),
            intProperty(device, kIOHIDPrimaryUsagePageKey),
            intProperty(device, kIOHIDPrimaryUsageKey),
            intProperty(device, kIOHIDMaxInputReportSizeKey)
        ))
    }
    print("Press each mouse button one at a time. Ctrl+C to stop.\n")

    if let runSeconds {
        DispatchQueue.main.asyncAfter(deadline: .now() + runSeconds) { exit(0) }
    }
    CFRunLoopRun()
    exit(0)
}
