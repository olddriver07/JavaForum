import XCTest

final class JavaForumUITests: XCTestCase {
    @MainActor
    func testLocalBackupSettingsWithoutNetwork() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let settings = app.tabBars.buttons.element(boundBy: 3)
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        let button = app.buttons["导入本地备份"]
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["导出本地备份"].isHittable)
        XCTAssertTrue(button.isHittable)
    }

    @MainActor
    func testRoutesCompactHomeAndSwitching() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let first = app.buttons["topic-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        XCTAssertFalse(app.navigationBars["JavBus 论坛"].exists)
        let boards = app.buttons["board-switch"]
        XCTAssertTrue(boards.exists)
        XCTAssertLessThan(boards.frame.minY, 90)
        let ordering = app.buttons["board-order"]
        XCTAssertTrue(ordering.exists)
        // The filter row sits directly below the switcher. No separate title or empty header.
        XCTAssertLessThanOrEqual(ordering.frame.minY - boards.frame.maxY, 8)
        XCTAssertLessThan(first.frame.minY - ordering.frame.maxY, 30)
        let routes = app.tabBars.buttons.element(boundBy: 3)
        routes.tap()
        let manage = app.buttons["routes-settings"]
        XCTAssertTrue(manage.waitForExistence(timeout: 4))
        manage.tap()
        XCTAssertTrue(app.navigationBars["线路管理"].waitForExistence(timeout: 5))
        let alternate = app.buttons["route-www.busdmm.casa"]
        XCTAssertTrue(alternate.waitForExistence(timeout: 4))
        let fixed = app.segmentedControls.buttons["固定当前"]
        fixed.tap()
        XCTAssertTrue(fixed.isSelected)
        app.buttons["测速"].tap()
        let candidate = app.buttons["approve-www.sample.example"]
        if !candidate.isHittable { app.swipeUp() }
        XCTAssertTrue(candidate.waitForExistence(timeout: 4))
        candidate.tap()
        let approve = app.alerts.buttons["验证并启用"]
        XCTAssertTrue(approve.waitForExistence(timeout: 4))
        approve.tap()
        XCTAssertTrue(app.buttons["route-www.sample.example"].waitForExistence(timeout: 4))
        if !alternate.isHittable { app.swipeDown() }
        alternate.tap()
        let confirm = app.alerts.buttons["切换线路"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        first.tap()
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 5))
        let reply = app.buttons.matching(identifier: "author-8").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        XCTAssertLessThan(reply.frame.height, 34)
        XCTAssertEqual(reply.value as? String, "2026-08-16 14:30")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        routes.tap()
        XCTAssertTrue(manage.waitForExistence(timeout: 4))
        manage.tap()
        let current = app.descendants(matching: .any)["current-www.busdmm.casa"]
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        XCTAssertTrue(fixed.isSelected)
    }

    @MainActor
    func testAuthorNavigationAndLinkTargets() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let first = app.buttons["topic-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["author-7"].exists)
        first.tap()
        let author = app.buttons.matching(identifier: "author-7").firstMatch
        XCTAssertTrue(author.waitForExistence(timeout: 6))
        author.tap()
        let topic = app.buttons["topic-92"]
        XCTAssertTrue(topic.waitForExistence(timeout: 4))
        XCTAssertTrue(app.navigationBars["海岸的主题"].exists)
        topic.tap()
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "旅行相册")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 6))
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.38)).tap()
        let prompt = app.alerts.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 4))
        XCTAssertTrue(prompt.staticTexts["https://pan.baidu.com/s/demo"].exists)
        prompt.buttons["确定"].tap()
        // The offline handler declines download schemes, just like a phone with no handler.
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.88)).tap()
        XCTAssertTrue(app.staticTexts["已复制链接"].waitForExistence(timeout: 3))
        let guide = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "查看拍摄地点")).firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 4))
        guide.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.78)).tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 4))
        XCTAssertTrue(prompt.staticTexts["https://example.invalid/guide?day=2"].exists)
        prompt.buttons["确定"].tap()
        let replyAuthor = app.buttons.matching(identifier: "author-8").firstMatch
        XCTAssertTrue(replyAuthor.waitForExistence(timeout: 4))
        replyAuthor.tap()
        XCTAssertTrue(app.navigationBars["远山的主题"].waitForExistence(timeout: 4))
        XCTAssertTrue(topic.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 4))
        app.buttons["author-9"].tap()
        XCTAssertTrue(app.navigationBars["小舟的主题"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testReadingPositionAfterPagingAndOwnerFilter() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let initial = app.buttons["topic-1"]
        XCTAssertTrue(initial.waitForExistence(timeout: 8))
        let target = app.buttons["topic-24"]
        for _ in 0..<12 {
            if target.exists && target.isHittable && target.frame.midY < app.frame.height - 140 && target.frame.minY > 90 { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(target.isHittable)
        let before = target.frame.minY
        target.tap()
        let filter = app.buttons["owner-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        // SwiftUI exposes the entire attributed paragraph as a single accessibility element.
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "旅行相册")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.89, dy: 0.38)).tap()
        XCTAssertTrue(app.buttons["仅复制链接"].waitForExistence(timeout: 3))
        app.buttons["仅复制链接"].tap()
        XCTAssertTrue(app.buttons["author-9"].exists)
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第 2 楼的内容")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        filter.tap()
        XCTAssertTrue(reply.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["第 4 楼的内容"].exists)
        filter.tap()
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(target.isHittable)
        XCTAssertEqual(target.frame.minY, before, accuracy: 2)
        XCTAssertFalse(initial.exists && initial.isHittable)
    }

    @MainActor
    func testThumbnailRowTapAndSwipe() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let photos = app.descendants(matching: .any).matching(identifier: "帖子配图")
        let photo = photos.firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        let position = photo.frame.midY
        let detail = app.buttons["owner-filter"]
        let close = app.buttons["关闭图片"]
        XCTAssertFalse(app.buttons["全屏查看图片"].exists)
        XCTAssertFalse(app.buttons["author-7"].exists)

        func checkTap(x: CGFloat, y: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x / app.frame.width, dy: y / app.frame.height)).tap()
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            XCTAssertFalse(close.exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(photo.waitForExistence(timeout: 5))
            XCTAssertEqual(photo.frame.midY, position, accuracy: 2)
        }
        let authorY = photo.frame.minY - 23
        checkTap(x: 33, y: authorY) // avatar
        checkTap(x: 65, y: authorY) // name
        checkTap(x: app.frame.width - 35, y: authorY) // replies
        checkTap(x: app.frame.width * 0.7, y: position) // empty space
        checkTap(x: photo.frame.midX, y: position)

        // The second board has a strip wider than the screen.
        app.buttons["board-switch"].tap()
        app.buttons["board-36"].tap()
        XCTAssertTrue(app.buttons["topic-102"].waitForExistence(timeout: 5))
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        let y = photo.frame.midY / app.frame.height
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: y))
        let fifth = photos.element(boundBy: 4)
        XCTAssertFalse(fifth.exists && app.frame.contains(fifth.frame))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(fifth.waitForExistence(timeout: 4))
        XCTAssertTrue(app.frame.contains(fifth.frame))
        XCTAssertFalse(detail.exists)
        XCTAssertFalse(close.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: y)).tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
    }

    @MainActor
    func testImageAndOtherTabs() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let topic = app.buttons["topic-2"]
        XCTAssertTrue(topic.waitForExistence(timeout: 8))
        topic.tap()
        let photo = app.buttons["全屏查看图片"]
        if !photo.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        photo.tap()
        let close = app.buttons["关闭图片"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons.element(boundBy: 2).tap()
        XCTAssertTrue(app.buttons["topic-90"].waitForExistence(timeout: 4))
        app.buttons["topic-90"].tap()
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons.element(boundBy: 1).tap()
        let input = app.searchFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("sea\n")
        XCTAssertTrue(app.buttons["topic-91"].waitForExistence(timeout: 5))
        app.buttons["topic-91"].tap()
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["topic-91"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testToggleWebsiteFavorite() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let topic = app.buttons["topic-1"]
        XCTAssertTrue(topic.waitForExistence(timeout: 6))
        topic.tap()
        let add = app.buttons["收藏帖子"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let remove = app.buttons["取消收藏"]
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        remove.tap()
        let keep = app.buttons["保留"]
        XCTAssertTrue(keep.waitForExistence(timeout: 4))
        keep.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        remove.tap()
        let confirm = app.sheets.buttons["取消收藏"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 4))
    }

    @MainActor
    func testSettingsAppearanceImagesAndCache() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader", "-offline-cellular"]
        app.launch()
        let settings = app.tabBars.buttons.element(boundBy: 3)
        let board = app.tabBars.buttons.element(boundBy: 0)
        let photo = app.descendants(matching: .any)["帖子配图"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        settings.tap()
        let system = app.buttons["theme-system"]
        XCTAssertTrue(system.waitForExistence(timeout: 6))
        XCTAssertTrue(system.isSelected)
        app.buttons["theme-light"].tap()
        XCTAssertTrue(app.buttons["theme-light"].isSelected)
        app.buttons["theme-dark"].tap()
        XCTAssertTrue(app.buttons["theme-dark"].isSelected)
        let previews = app.switches["show-thumbnails"]
        previews.switches.firstMatch.tap()
        board.tap()
        XCTAssertTrue(app.buttons["topic-2"].waitForExistence(timeout: 5))
        XCTAssertFalse(photo.exists)
        settings.tap()
        XCTAssertTrue(app.buttons["theme-dark"].isSelected)
        previews.switches.firstMatch.tap()
        let mode = app.buttons["image-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 4))
        mode.tap()
        app.buttons["仅 Wi-Fi 自动加载"].tap()
        let clear = app.buttons["clear-cache"]
        if !clear.isHittable { app.swipeUp() }
        clear.tap()
        app.alerts.buttons["清理"].tap()
        let cache = app.switches["cache-enabled"]
        cache.switches.firstMatch.tap()
        XCTAssertFalse(app.switches["wifi-preload"].isEnabled)
        board.tap()
        let placeholder = app.images["未加载的配图"]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        placeholder.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 5))
        let manual = app.buttons["加载图片"]
        if !manual.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.tap()
        XCTAssertTrue(app.buttons["全屏查看图片"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAnimatedGIFPlaybackAndFullscreen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let settings = app.tabBars.buttons.element(boundBy: 3)
        XCTAssertTrue(settings.waitForExistence(timeout: 7))
        settings.tap()
        let auto = app.switches["gif-autoplay"]
        XCTAssertTrue(auto.waitForExistence(timeout: 4))
        auto.switches.firstMatch.tap()
        app.tabBars.buttons.element(boundBy: 0).tap()
        let topic = app.buttons["topic-1"]
        XCTAssertTrue(topic.waitForExistence(timeout: 4))
        topic.tap()
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 5))
        let gif = app.buttons["全屏查看 GIF"]
        let play = app.buttons["播放 GIF"]
        let pause = app.buttons["暂停 GIF"]
        if !play.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(gif.waitForExistence(timeout: 5))
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        let before = gif.screenshot().pngRepresentation
        let moving = (0..<4).contains { _ in gif.screenshot().pngRepresentation != before }
        XCTAssertTrue(moving)
        pause.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 4))
        let held = gif.screenshot().pngRepresentation
        XCTAssertEqual(held, gif.screenshot().pngRepresentation)
        gif.tap()
        let close = app.buttons["关闭图片"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        let fullscreen = app.buttons["fullscreen-gif"]
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 3))
        XCTAssertEqual(fullscreen.label, "播放 GIF")
        fullscreen.tap()
        XCTAssertEqual(fullscreen.label, "暂停 GIF")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        fullscreen.tap()
        XCTAssertEqual(fullscreen.label, "播放 GIF")
        close.tap()
        XCTAssertTrue(gif.waitForExistence(timeout: 4))
        XCTAssertTrue(play.waitForExistence(timeout: 4))
    }

    @MainActor
    func testGIFAutoplayInLightAppearance() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let settings = app.tabBars.buttons.element(boundBy: 3)
        XCTAssertTrue(settings.waitForExistence(timeout: 7))
        settings.tap()
        let light = app.buttons["theme-light"]
        XCTAssertTrue(light.waitForExistence(timeout: 4))
        light.tap()
        XCTAssertTrue(light.wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.tabBars.buttons.element(boundBy: 0).tap()
        let topic = app.buttons["topic-1"]
        XCTAssertTrue(topic.waitForExistence(timeout: 5))
        topic.tap()
        let gif = app.buttons["全屏查看 GIF"]
        let pause = app.buttons["暂停 GIF"]
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 5))
        if !pause.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(gif.waitForExistence(timeout: 6))
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        gif.tap()
        let fullscreen = app.buttons["fullscreen-gif"]
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 4))
        XCTAssertEqual(fullscreen.label, "暂停 GIF")
        app.buttons["关闭图片"].tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        let before = gif.screenshot().pngRepresentation
        XCTAssertTrue((0..<5).contains { _ in gif.screenshot().pngRepresentation != before })
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(topic.waitForExistence(timeout: 4))
        settings.tap()
        XCTAssertTrue(light.waitForExistence(timeout: 4))
        XCTAssertTrue(light.isSelected)
    }

    @MainActor
    func testPullToRefresh() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let first = app.buttons["topic-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        let before = first.frame.minY
        for theme in ["dark", "light"] {
            app.tabBars.buttons.element(boundBy: 3).tap()
            app.buttons["theme-" + theme].tap()
            app.tabBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(first.waitForExistence(timeout: 4))
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.45)
            XCTAssertEqual(first.frame.minY, before, accuracy: 2)
            XCTAssertFalse(app.navigationBars["板块"].exists)
        }
    }

    @MainActor
    func testBoardMenusFilterSwitchAndReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-offline-reader"]
        app.launch()
        let first = app.buttons["topic-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        func choose(_ menu: String, _ option: String) {
            let control = app.buttons["board-" + menu]
            XCTAssertTrue(control.waitForExistence(timeout: 4))
            control.tap()
            let item = app.buttons[option]
            XCTAssertTrue(item.waitForExistence(timeout: 4))
            item.tap()
        }
        choose("switch", "board-36")
        let second = app.buttons["topic-101"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertFalse(first.exists)
        choose("category", "category-1")
        XCTAssertTrue(app.buttons["board-reset"].waitForExistence(timeout: 4))
        choose("order", "order-1")
        XCTAssertTrue(app.buttons["board-order"].label.contains("發帖時間"))
        XCTAssertTrue(app.buttons["board-category"].label.contains("带带我"))
        second.tap()
        XCTAssertTrue(app.buttons["owner-filter"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["board-order"].label.contains("發帖時間"))
        choose("switch", "board-2")
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["board-reset"].exists)
        choose("special", "special-1")
        XCTAssertTrue(app.buttons["board-special"].label.contains("投票"))
        choose("time", "time-1")
        XCTAssertTrue(app.buttons["board-time"].label.contains("一天"))
        let digest = app.buttons["quick-3"]
        digest.tap()
        XCTAssertTrue(digest.wait(for: \.isSelected, toEqual: true, timeout: 4))
        app.buttons["board-reset"].tap()
        XCTAssertFalse(app.buttons["board-reset"].exists)
        choose("switch", "board-36")
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["board-category"].label.contains("带带我"))
        XCTAssertTrue(app.buttons["board-order"].label.contains("發帖時間"))
    }
}
