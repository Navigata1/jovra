import Observation
import SwiftUI
import UIKit
import XCTest
@testable import Jovra

@MainActor
final class SearchInputPresentationTests: XCTestCase {
    // The full accented prompt retained in the actual #584 textClipped failure.
    private let full = "[# S̈ëa̧r̀c̥h̃ p̊l̀a̧y̧ër̀ş, c̥o̥u̥r̀t̃ş, ño̥t̃ëş #]"
    private let short = "[# S̈ëa̧r̀c̥h̃ #]"

    func testSearchPromptFitsTheNativeWidthWithoutLosingItsScopeOrShrinkingText() async throws {
        // This is the fitting boundary control, not a substitute for the original 297.33 pt app audit.
        let fixture = InputState(width: 200)
        let host = try mount(fixture)
        defer { host.close() }
        let input = try await field(in: host.window)
        let normalFont = try XCTUnwrap(input.font).pointSize
        XCTAssertEqual(input.accessibilityLabel, full)
        XCTAssertEqual(input.placeholder, short)
        assertPromptFits(input)
        XCTAssertGreaterThanOrEqual(input.bounds.height, 64)

        fixture.width = 900
        try await waitForPlaceholder(full, in: input)
        XCTAssertEqual(input.font?.pointSize, normalFont, "Wide layouts restore the whole prompt, not a smaller font")
        assertPromptFits(input)

        fixture.width = 297.33333333333337
        fixture.size = .accessibility5
        try await waitForPlaceholder(short, in: input)
        XCTAssertGreaterThan(try XCTUnwrap(input.font).pointSize, normalFont)
        XCTAssertEqual(input.accessibilityLabel, full)
        assertPromptFits(input)
    }

    func testTypingClearingAndResizingKeepTheSameFocusedNativeInput() async throws {
        let title = "Search players, courts, notes"
        let fixture = InputState(width: 297.33333333333337)
        let host = try mount(fixture, title: title, compact: "Search")
        defer { host.close() }
        let input = try await field(in: host.window)
        XCTAssertEqual(input.placeholder, title, "Normal text keeps the whole search scope when it fits")
        XCTAssertTrue(input.becomeFirstResponder())
        input.insertText("Alex")
        try await waitUntil { fixture.text == "Alex" && input.attributedPlaceholder == nil }
        fixture.width = 160
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(input.isFirstResponder)
        XCTAssertEqual(input.text, "Alex")
        XCTAssertEqual(input.accessibilityLabel, title)

        fixture.text = ""
        try await waitForPlaceholder("Search", in: input)
        XCTAssertTrue(input.isFirstResponder, "Clearing or choosing a fitting prompt must not rebuild/resign the field")
        XCTAssertEqual(input.text, "")
        assertPromptFits(input)
        let current = try await field(in: host.window)
        XCTAssertTrue(current === input)
    }

    private func assertPromptFits(_ input: UITextField, file: StaticString = #filePath, line: UInt = #line) {
        guard let prompt = input.attributedPlaceholder else { return XCTFail("Expected the visible prompt", file: file, line: line) }
        XCTAssertLessThanOrEqual(ceil(prompt.size().width), input.placeholderRect(forBounds: input.bounds).width,
                                 "The actual native placeholder must fit its laid-out text rectangle", file: file, line: line)
    }

    private func waitForPlaceholder(_ expected: String, in field: UITextField) async throws {
        try await waitUntil { field.placeholder == expected }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The actual native input did not reach the expected state")
    }

    private func field(in view: UIView) async throws -> UITextField {
        func find(_ view: UIView) -> UITextField? {
            if let field = view as? UITextField, field.accessibilityIdentifier == "search.fixture" { return field }
            return view.subviews.lazy.compactMap(find).first
        }
        try await waitUntil { find(view) != nil }
        return try XCTUnwrap(find(view))
    }

    private func mount(_ state: InputState, title: String? = nil, compact: String? = nil) throws -> InputHost {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        XCTAssertEqual(scenes.count, 1)
        let scene = try XCTUnwrap(scenes.count == 1 ? scenes.first : nil)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: InputFixture(state: state, full: title ?? full, short: compact ?? short))
        window.makeKeyAndVisible()
        return InputHost(window: window, previous: previous)
    }
}

@MainActor @Observable private final class InputState {
    var width: CGFloat
    var size = DynamicTypeSize.large
    var text = ""
    init(width: CGFloat) { self.width = width }
}

private struct InputFixture: View {
    @Bindable var state: InputState
    let full: String
    let short: String
    var body: some View {
        JovraTextInput(text: $state.text, title: full, identifier: "search.fixture",
                       placeholder: full, compactPlaceholder: short, autocapitalization: .none, returnKey: .search)
            .frame(width: state.width)
            .environment(\.dynamicTypeSize, state.size)
    }
}

@MainActor private struct InputHost {
    let window: UIWindow
    let previous: UIWindow?
    func close() { window.endEditing(true); window.isHidden = true; previous?.makeKey() }
}
