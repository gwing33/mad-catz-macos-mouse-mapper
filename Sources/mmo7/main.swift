import Foundation

// Match on vendor only: the product ID is 0x1C02 when wired, and the 2.4GHz
// receiver is expected to enumerate with a different one.
let madCatzVendorID = 0x0738

let usageText = """
    Usage: mmo7 <command>

      sniff [--all] [--seconds N]
          Print what each mouse button sends. --all includes pointer motion,
          raw mouse reports and repeated status reports.

      remap [--keys f14|numpad] [--watch]
          Remap the mouse's 1-7 keys to F14-F19 and Mission Control
          (default) or Keypad 1-7.
          --watch keeps running and reapplies whenever the mouse reconnects.
          Needs Input Monitoring for the app or agent running it.

      unmap
          Remove the mapping so the buttons send 1-7 again.
    """

setvbuf(stdout, nil, _IOLBF, 0)

var arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else {
    print(usageText)
    exit(64)
}
arguments.removeFirst()

switch command {
case "sniff":
    runSniffer(arguments)
case "remap":
    runRemap(arguments)
case "unmap":
    runUnmap()
case "check-access":
    // Used by `remap --watch` to check Input Monitoring in a fresh process.
    exit(hasInputMonitoring() ? 0 : 1)
default:
    print(usageText)
    exit(64)
}
