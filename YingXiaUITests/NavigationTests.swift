import XCTest

final class NavigationTests: XCTestCase {
    @MainActor
    private func capture(_ name: String) {
        let image = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    /// A card can be hittable while only a few pixels lie above the search bar.
    /// Reveal its center inside the scroll view before testing the actual tap.
    @MainActor
    private func reveal(_ card: XCUIElement, in app: XCUIApplication) -> Bool {
        let screen = app.frame
        let top = screen.minY + 110
        let bottom = screen.maxY - 120
        for _ in 0..<7 {
            let exists = card.exists
            let y = exists ? card.frame.midY : screen.maxY
            if exists && (top...bottom).contains(y) && card.isHittable { return true }
            let down = exists && y < top
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.51, dy: down ? 0.31 : 0.67))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.51, dy: down ? 0.67 : 0.31))
            start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        return card.exists && card.isHittable
    }

    #if YINGXIA_CI_PHOTOS && targetEnvironment(simulator)
    @MainActor
    private func exportRepair(in app: XCUIApplication, captureAs name: String) {
        let process = app.buttons["process"]
        XCTAssertTrue(process.isEnabled, app.debugDescription)
        XCTAssertTrue(process.isHittable, app.debugDescription)
        process.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let completed = app.navigationBars["处理完成"]
        let cancel = app.buttons["processing.cancel"]
        // The button must yield to progress or the result before waiting for a
        // slow codec. A missed tap must not be mistaken for a slow prediction.
        if !completed.waitForExistence(timeout: 3) && !cancel.exists && !completed.exists {
            capture("RepairFailure")
            return XCTFail("点按后没有进入处理或结果页。\(app.debugDescription)")
        }
        guard completed.waitForExistence(timeout: name == "RepairAIExport" ? 360 : 180) else {
            capture("RepairFailure")
            return XCTFail("去水印没有到达结果页。\(app.debugDescription)")
        }
        if name == "RepairStampExport" || name == "RepairAIExport" {
            XCTAssertTrue(app.buttons["result.still"].waitForExistence(timeout: 30), app.debugDescription)
            capture(name)
        } else {
            let output = app.descendants(matching: .any).matching(identifier: "repair.outputFrame").firstMatch
            XCTAssertTrue(output.waitForExistence(timeout: 60), app.debugDescription)
            capture(name)
            app.buttons["repair.play"].tap()
            let back = app.buttons["repair.return"]
            XCTAssertTrue(back.waitForExistence(timeout: 30), app.debugDescription)
            back.tap()
            XCTAssertTrue(output.waitForExistence(timeout: 60), app.debugDescription)
        }
    }

    @MainActor
    func testWallpaperAndWatermarkEditorsExport() throws {
        continueAfterFailure = false
        for wall in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = [wall ? "-verifyWallpaper" : "-verifyWatermark",
                                   "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
            app.launch()
            let proof = app.descendants(matching: .any).matching(identifier: "studio.proof").firstMatch
            XCTAssertTrue(proof.waitForExistence(timeout: 60), app.debugDescription)
            if wall {
                let style = app.segmentedControls.buttons["奶油相纸"]
                XCTAssertTrue(reveal(style, in: app), app.debugDescription)
                style.tap()
                app.segmentedControls.buttons["弥散氛围"].tap()
                let date = app.buttons["studio.date"]
                XCTAssertTrue(reveal(date, in: app), app.debugDescription)
                date.tap()
                XCTAssertTrue(reveal(proof, in: app), app.debugDescription)
                capture("StudioWallProof")
            } else {
                let tiled = app.segmentedControls.buttons["全屏平铺"]
                XCTAssertTrue(reveal(tiled, in: app), app.debugDescription)
                tiled.tap()
                app.segmentedControls.buttons["透明度与字号"].tap()
                XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
                capture("StudioMarkProof")
            }
            let save = app.buttons["studio.export"]
            XCTAssertTrue(save.isEnabled, app.debugDescription)
            save.tap()
            XCTAssertTrue(app.navigationBars["处理完成"].waitForExistence(timeout: 90), app.debugDescription)
            XCTAssertTrue(app.buttons["result.still"].waitForExistence(timeout: 30), app.debugDescription)
            capture(wall ? "StudioWallFile" : "StudioMarkFile")
            app.terminate()
        }
    }

    @MainActor
    func testAIPreviewAndExportPhoto() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-verifySyntheticStamp", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let canvas = app.descendants(matching: .any).matching(identifier: "repair.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 60), app.debugDescription)
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.16))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.79, dy: 0.84))
        start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        let ai = app.switches["repair.ai"].firstMatch
        XCTAssertTrue(reveal(ai, in: app), app.debugDescription)
        ai.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let ink = app.buttons["repair.white"]
        XCTAssertTrue(reveal(ink, in: app), app.debugDescription)
        ink.tap()
        XCTAssertTrue(app.staticTexts["repair.coverage"].waitForExistence(timeout: 60), app.debugDescription)
        let preview = app.segmentedControls.buttons["修补预览"]
        XCTAssertTrue(reveal(preview, in: app), app.debugDescription)
        preview.tap()
        let status = app.staticTexts["repair.previewStatus"].firstMatch
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "AI 修补预览"), object: status)
        // CPU-only simulators can take several minutes on the first 800 px
        // Core ML prediction. Still require the actual preview before export.
        guard XCTWaiter.wait(for: [shown], timeout: 420) == .completed else {
            capture("RepairFailure")
            return XCTFail("AI 修补预览没有就绪。\(app.debugDescription)")
        }
        capture("RepairAIPreview")
        exportRepair(in: app, captureAs: "RepairAIExport")
    }

    @MainActor
    func testRepairExtractsFixedWhiteLettersInEditor() throws {
        checkWhiteEditor(argument: "-verifySyntheticWhite", screen: "视频去水印", shot: "RepairWhite")
    }

    @MainActor
    func testRepairExtractsPhotoWhiteLettersInEditor() throws {
        checkWhiteEditor(argument: "-verifySyntheticStamp", screen: "图片去水印", shot: "RepairStamp")
    }

    @MainActor
    private func checkWhiteEditor(argument: String, screen: String, shot: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [argument, "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.navigationBars[screen].waitForExistence(timeout: 60), app.debugDescription)
        let canvas = app.descendants(matching: .any).matching(identifier: "repair.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 60), app.debugDescription)
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.16))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.79, dy: 0.84))
        start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        let button = app.buttons["repair.white"]
        XCTAssertTrue(reveal(button, in: app), app.debugDescription)
        button.tap()
        let status = app.descendants(matching: .any).matching(identifier: "repair.coverage").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(status.label.contains("白字占框内"), status.label)
        let detected = status.label
        let wider = app.segmentedControls.buttons["外扩 1"].firstMatch
        XCTAssertTrue(reveal(wider, in: app), app.debugDescription)
        wider.tap()
        XCTAssertTrue(wider.isSelected)
        XCTAssertNotEqual(status.label, detected)
        let restore = app.segmentedControls.buttons["原范围"].firstMatch
        restore.tap()
        XCTAssertTrue(restore.isSelected)
        XCTAssertEqual(status.label, detected)
        capture(shot)
        exportRepair(in: app, captureAs: shot + "Export")
    }

    @MainActor
    func testRepairEditorDrawUndoPreviewAndExport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-verifySyntheticRepair", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let canvas = app.descendants(matching: .any).matching(identifier: "repair.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 60), app.debugDescription)
        let process = app.buttons["process"]
        XCTAssertTrue(process.waitForExistence(timeout: 10))
        XCTAssertFalse(process.isEnabled)
        XCTAssertGreaterThan(canvas.frame.height, 80)
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.18))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.23, dy: 0.78))
        start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.10)
        let enabled = NSPredicate(format: "enabled == YES")
        let ready = XCTNSPredicateExpectation(predicate: enabled, object: process)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, app.debugDescription)
        capture("RepairBox")
        app.buttons["repair.undo"].tap()
        XCTAssertFalse(process.isEnabled)
        app.buttons["repair.redo"].tap()
        XCTAssertTrue(process.isEnabled)
        app.segmentedControls.buttons["修补预览"].tap()
        capture("RepairPreview")
        exportRepair(in: app, captureAs: "RepairExport")
    }

    @MainActor
    func testSavesEachPairAsOnePlayableLivePhotoInDisposableSimulator() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-verifySyntheticPhoto", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permission = NSPredicate(format: "label IN %@", [
            "Allow Full Access", "Allow Access to All Photos", "Allow All Photos",
            "允许完全访问", "允许访问所有照片", "允许完全访问权限"
        ] as NSArray)
        let result = app.staticTexts["photo.test"]
        let limit = Date().addingTimeInterval(120)
        while Date() < limit {
            for host in [springboard, app] {
                let allow = host.buttons.matching(permission).firstMatch
                if allow.exists && allow.isHittable {
                    allow.tap()
                    break
                }
            }
            if result.exists {
                let label = result.label
                if label == "Five playable Live Photos" {
                    print("PhotoKit read back one native, two Windows and two Android Live Photos")
                    return
                }
                if label.hasPrefix("Failed:") { return XCTFail(label) }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        capture("PhotoFailure")
        XCTFail("No PhotoKit confirmation. \(springboard.alerts.debugDescription) \(app.debugDescription)")
    }
    #endif

    @MainActor
    func testToolboxNavigationAndLiveImportMode() throws {
        verifyTools(["视频转实况", "图片格式转换", "图片压缩", "清除 EXIF", "图片去水印", "拍立得壁纸", "图片加水印", "长图拼接"])
    }

    @MainActor
    func testVideoToolNavigation() throws {
        verifyTools(["视频去水印", "视频倒放", "视频转 GIF", "提取音频", "镜像与旋转", "视频变速", "视频压缩"], category: "视频")
    }

    @MainActor
    func testAudioToolNavigation() throws {
        verifyTools(["音频格式转换", "音频裁剪"], category: "音频")
    }

    @MainActor
    private func verifyTools(_ titles: [String], category: String? = nil) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
        let all = app.descendants(matching: .any)
        let name = "视频转实况"
        let home = all.matching(identifier: "history").firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 30))
        if let category {
            let tab = app.segmentedControls.firstMatch.buttons[category]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            // On a cold simulator a tap can return before SwiftUI has replaced the grid.
            let previous = app.buttons["tool.图片格式转换"]
            let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == NO"), object: previous)
            guard XCTWaiter.wait(for: [removed], timeout: 20) == .completed else {
                capture("NavigationFailure")
                return XCTFail("切换到\(category)后仍显示图片工具")
            }
        }
        for title in titles {
            let card = all.matching(identifier: "tool." + title).firstMatch
            guard reveal(card, in: app) else {
                capture("NavigationFailure")
                return XCTFail("无法显示 \(title) \(app.debugDescription)")
            }
            if title == name { capture("YingXiaHome") }
            card.tap()
            let files = app.buttons.matching(identifier: "pick.files").firstMatch
            let photos = app.buttons.matching(identifier: "pick.photos").firstMatch
            guard files.waitForExistence(timeout: 15) else {
                capture("NavigationFailure")
                return XCTFail("缺少文件导入入口 \(title) \(app.debugDescription)")
            }
            XCTAssertTrue(app.navigationBars[title].exists, "跳转页面与所选工具不一致 \(title)")
            if title.hasPrefix("音频") {
                XCTAssertFalse(photos.exists)
            } else {
                XCTAssertTrue(photos.exists, "缺少相册入口 \(title)")
            }
            if title == name {
                let modes = app.segmentedControls.firstMatch
                XCTAssertTrue(modes.waitForExistence(timeout: 5))
                modes.buttons["导入已有配对"].tap()
                let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == NO"), object: photos)
                XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 25), .completed, app.debugDescription)
                XCTAssertTrue(files.exists)
                modes.buttons["从视频制作"].tap()
                XCTAssertTrue(photos.waitForExistence(timeout: 25), app.debugDescription)
                capture("YingXiaLivePhoto")
            }
            app.navigationBars[title].buttons.firstMatch.tap()
            XCTAssertTrue(home.waitForExistence(timeout: 8))
        }
        if category == nil {
            home.tap()
            XCTAssertTrue(app.staticTexts["暂无导出"].waitForExistence(timeout: 8))
        }
    }
}
