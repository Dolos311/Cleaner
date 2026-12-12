//
//  CLAppShortcuts.swift
//  Cleaner
//
//  Native iOS AppIntents & AppShortcutsProvider enabling background Safe-mode
//  cache cleaning directly from Shortcuts, Siri, Back Tap, and Action Button
//  without opening the app.
//  GPL-3.0-or-later.
//

import AppIntents
import Foundation

@available(iOS 16.0, *)
struct CLQuickCleanIntent: AppIntent {
    static var title: LocalizedStringResource = "安全清理缓存"
    static var description = IntentDescription("无需打开 Cleaner，在后台按 Safe 模式自动清理可确认安全的普通缓存与临时文件，并保护信任白名单与重要数据。")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message: String = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                wq_set_container_label_resolver(wq_bundle_id_for_container)
                wq_set_container_list_provider(wq_ls_container_paths)
                let summary = cl_headless_safe_clean()
                continuation.resume(returning: summary.humanMessage)
            }
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 16.0, *)
struct CLCheckCacheIntent: AppIntent {
    static var title: LocalizedStringResource = "检查可清理空间"
    static var description = IntentDescription("无需打开 Cleaner，在后台扫描当前可安全释放的缓存空间大小。")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message: String = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                wq_set_container_label_resolver(wq_bundle_id_for_container)
                wq_set_container_list_provider(wq_ls_container_paths)
                let summary = cl_headless_safe_scan()
                continuation.resume(returning: summary.humanMessage)
            }
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 16.0, *)
struct CLAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CLQuickCleanIntent(),
            phrases: [
                "用 \(.applicationName) 清理缓存",
                "使用 \(.applicationName) 安全清理",
                "Run \(.applicationName) Quick Clean"
            ],
            shortTitle: "安全清理缓存",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: CLCheckCacheIntent(),
            phrases: [
                "用 \(.applicationName) 检查缓存",
                "Check cache with \(.applicationName)"
            ],
            shortTitle: "检查可清理空间",
            systemImageName: "gauge.with.dots.needle.bottom.50percent"
        )
    }
}
