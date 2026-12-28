// scripts/deneme.sh için sahte program. Açılınca içindeki yardımcıyı başlatır;
// yardımcı, program kapandıktan sonra verilen saniye kadar daha yaşar.
import AppKit

let arguments = CommandLine.arguments
if arguments.count == 3, arguments[1] == "yardimci", let seconds = UInt32(arguments[2]) {
    while getppid() != 1 { usleep(50_000) }
    sleep(seconds)
    exit(0)
}
let helper = Process()
helper.executableURL = URL(fileURLWithPath: arguments[1])
helper.arguments = ["yardimci", arguments[2]]
try helper.run()
NSApplication.shared.setActivationPolicy(.regular)
NSApp.run()
