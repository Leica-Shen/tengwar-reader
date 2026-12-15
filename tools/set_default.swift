// 把 .md / .xlsx / .csv / .tsv / .json 的默认打开程序指向 Tengwar Reader
// 用法：swift tools/set_default.swift [bundle-id]
import CoreServices
import Foundation

let bundleID = (CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "app.tengwar.reader") as CFString
let utis = [
    "net.daringfireball.markdown",
    "org.openxmlformats.spreadsheetml.sheet",
    "public.comma-separated-values-text",
    "public.tab-separated-values-text",
    "public.json",
]

for uti in utis {
    let key = uti as CFString
    let before = LSCopyDefaultRoleHandlerForContentType(key, .viewer)?.takeRetainedValue() as String? ?? "(none)"
    let status = LSSetDefaultRoleHandlerForContentType(key, .viewer, bundleID)
    let after = LSCopyDefaultRoleHandlerForContentType(key, .viewer)?.takeRetainedValue() as String? ?? "(none)"
    print("\(uti)\n  之前: \(before)\n  现在: \(after)" + (status == 0 ? "" : "  (设置返回 \(status))"))
}
