//
//  AnimatableTypingTextModelTests.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import XCTest
import Combine
@testable import Onboarding

#if canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#endif

final class AnimatableTypingTextModelTests: XCTestCase {
    private var factoryMock: MockTimerFactory!
    private var cancellables: Set<AnyCancellable>!

    override func setUpWithError() throws {
        try super.setUpWithError()

        factoryMock = MockTimerFactory()
        cancellables = []
    }

    override func tearDownWithError() throws {
        factoryMock = nil
        cancellables = nil
        try super.tearDownWithError()
    }

    func testWhenStartAnimatingIsCalledThenTimerIsStarted() {
        // GIVEN
        let sut = AnimatableTypingTextModel(text: NSAttributedString(string: "Hello World!!!"), onTypingFinished: nil, timerFactory: factoryMock)
        XCTAssertFalse(factoryMock.didCallMakeTimer)
        XCTAssertNil(factoryMock.capturedInterval)
        XCTAssertNil(factoryMock.capturedRepeats)

        // WHEN
        sut.startAnimating()

        // THEN
        XCTAssertTrue(factoryMock.didCallMakeTimer)
        XCTAssertEqual(factoryMock.capturedInterval, 0.02)
        XCTAssertEqual(factoryMock.capturedRepeats, true)
    }

    func testWhenStopAnimatingIsCalledThenTimerIsInvalidate() throws {
        // GIVEN
        let sut = AnimatableTypingTextModel(text: NSAttributedString(string: "Hello World!!!"), onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        XCTAssertFalse(timerMock.didCallInvalidate)

        // WHEN
        sut.stopAnimating()

        // THEN
        XCTAssertTrue(timerMock.didCallInvalidate)
    }

    func testWhenTimerFiresThenTypedTextIsPublished_iOS15() throws {
        // GIVEN
        let text = NSAttributedString(string: "Hello World!!!")
        var typedText: NSAttributedString = .init(string: "")
        let sut = AnimatableTypingTextModel(text: text, onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        sut.$typedAttributedText
            .dropFirst()
            .sink { attributedString in
                typedText = attributedString
            }
            .store(in: &cancellables)
        XCTAssertTrue(typedText.string.isEmpty)

        for i in 0 ..< text.length {
            // WHEN
            timerMock.fire()

            // THEN
            XCTAssertTrue(isAttributedStringColorsCorrect(typedText, visibleLength: i + 1))
        }
    }

    func testWhenStopAnimatingIsCalledThenWholeTextIsPublished_iOS15() throws {
        // GIVEN
        let text = NSAttributedString(string: "Hello World!!!")
        var typedText: NSAttributedString = .init(string: "")
        let sut = AnimatableTypingTextModel(text: text, onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        sut.$typedAttributedText
            .dropFirst()
            .sink { attributedString in
                typedText = attributedString
            }
            .store(in: &cancellables)
        XCTAssertTrue(typedText.string.isEmpty)
        timerMock.fire()

        // WHEN
        sut.stopAnimating()

        // THEN the string does not have any clear character
        XCTAssertEqual(typedText, text)
        let attributes = typedText.attributes(at: 0, effectiveRange: nil)
        let foregroundcColor = attributes[.foregroundColor] as? PlatformColor
        XCTAssertNil(foregroundcColor)
    }

    func testWhenTimerFiresLastCharOfTextThenTimerIsInvalidated() throws {
        // GIVEN
        let text = NSAttributedString(string: "Hello World!!!")
        let sut = AnimatableTypingTextModel(text: text, onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        XCTAssertFalse(timerMock.didCallInvalidate)

        // WHEN
        text.string.forEach { _ in
            timerMock.fire()
        }
        timerMock.fire() // Simulate timer firing after whole text shown

        // THEN
        XCTAssertTrue(timerMock.didCallInvalidate)
    }

    func testWhenTimerFinishesThenOnTypingFinishedBlockIsCalled() throws {
        // GIVEN
        let expectation = self.expectation(description: #function)
        let text = NSAttributedString(string: "Hello World!!!")
        let sut = AnimatableTypingTextModel(text: text, onTypingFinished: { expectation.fulfill() }, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)

        // WHEN
        text.string.forEach { _ in
            timerMock.fire()
        }
        timerMock.fire() // Simulate timer firing after whole text shown

        // THEN
        waitForExpectations(timeout: 2.0)
    }

    // MARK: - Inline Image Attachments

    func testWhenAttributedStringHasInlineImageThenAttachmentIsHiddenBeforeCursorReachesIt() throws {
        // GIVEN: "AB" + image attachment + "CD" — 5 characters total, attachment at index 2
        let attachmentImage = makeTestImage()
        let attachmentBounds = CGRect(x: 0, y: -2, width: 16, height: 16)
        let attachment = NSTextAttachment()
        attachment.image = attachmentImage
        attachment.bounds = attachmentBounds

        let message = NSMutableAttributedString(string: "AB")
        message.append(NSAttributedString(attachment: attachment))
        message.append(NSAttributedString(string: "CD"))

        var typedText: NSAttributedString = .init(string: "")
        let sut = AnimatableTypingTextModel(text: message, onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        sut.$typedAttributedText
            .dropFirst()
            .sink { typedText = $0 }
            .store(in: &cancellables)

        // WHEN cursor has revealed only the first character ("A"), attachment is still ahead.
        timerMock.fire()

        // THEN attachment at index 2 is replaced with an empty placeholder of the same bounds
        // so the layout is preserved but the original image is not visible.
        XCTAssertTrue(isAttachmentHidden(typedText, at: 2, expectedBounds: attachmentBounds))

        // WHEN cursor reaches the attachment position (visibleLength == 2, attachment is at 2 — still hidden).
        timerMock.fire()
        XCTAssertTrue(isAttachmentHidden(typedText, at: 2, expectedBounds: attachmentBounds))

        // WHEN cursor advances past the attachment (visibleLength == 3), the image becomes visible.
        timerMock.fire()
        XCTAssertTrue(isAttachmentVisible(typedText, at: 2, expectedImage: attachmentImage))
    }

    func testWhenSkipIsCalledThenInlineImageAttachmentIsRestored() {
        // GIVEN
        let attachmentImage = makeTestImage()
        let attachment = NSTextAttachment()
        attachment.image = attachmentImage
        attachment.bounds = CGRect(x: 0, y: -2, width: 16, height: 16)

        let message = NSMutableAttributedString(string: "AB")
        message.append(NSAttributedString(attachment: attachment))
        message.append(NSAttributedString(string: "CD"))

        var typedText: NSAttributedString = .init(string: "")
        let sut = AnimatableTypingTextModel(text: message, onTypingFinished: nil, timerFactory: factoryMock)
        sut.$typedAttributedText
            .dropFirst()
            .sink { typedText = $0 }
            .store(in: &cancellables)

        // WHEN
        sut.skip()

        // THEN length is preserved and the attachment image is the original (visible).
        XCTAssertEqual(typedText.length, message.length)
        XCTAssertTrue(isAttachmentVisible(typedText, at: 2, expectedImage: attachmentImage))
    }

    func testWhenStopAnimatingIsCalledThenInlineImageAttachmentIsVisible() throws {
        // GIVEN
        let attachmentImage = makeTestImage()
        let attachment = NSTextAttachment()
        attachment.image = attachmentImage
        attachment.bounds = CGRect(x: 0, y: -2, width: 16, height: 16)

        let message = NSMutableAttributedString(string: "AB")
        message.append(NSAttributedString(attachment: attachment))
        message.append(NSAttributedString(string: "CD"))

        var typedText: NSAttributedString = .init(string: "")
        let sut = AnimatableTypingTextModel(text: message, onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        sut.$typedAttributedText
            .dropFirst()
            .sink { typedText = $0 }
            .store(in: &cancellables)
        timerMock.fire() // Reveal one character so the attachment would otherwise be hidden.

        // WHEN
        sut.stopAnimating()

        // THEN the published string is the original — attachment image restored.
        XCTAssertTrue(isAttachmentVisible(typedText, at: 2, expectedImage: attachmentImage))
    }

    func testWhenTimerFiresFullyThenAllInlineImageAttachmentsAreVisible() throws {
        // GIVEN: image + "AB" + image — 4 characters total, attachments at indices 0 and 3
        let firstImage = makeTestImage()
        let firstAttachment = NSTextAttachment()
        firstAttachment.image = firstImage
        firstAttachment.bounds = CGRect(x: 0, y: -1, width: 12, height: 12)

        let secondImage = makeTestImage()
        let secondAttachment = NSTextAttachment()
        secondAttachment.image = secondImage
        secondAttachment.bounds = CGRect(x: 0, y: -2, width: 18, height: 18)

        let message = NSMutableAttributedString(attachment: firstAttachment)
        message.append(NSAttributedString(string: "AB"))
        message.append(NSAttributedString(attachment: secondAttachment))

        var typedText: NSAttributedString = .init(string: "")
        let sut = AnimatableTypingTextModel(text: message, onTypingFinished: nil, timerFactory: factoryMock)
        sut.startAnimating()
        let timerMock = try XCTUnwrap(factoryMock.createdTimer)
        sut.$typedAttributedText
            .dropFirst()
            .sink { typedText = $0 }
            .store(in: &cancellables)

        // WHEN every character has been revealed
        for _ in 0..<message.length {
            timerMock.fire()
        }

        // THEN both attachments are restored to their original images.
        XCTAssertTrue(isAttachmentVisible(typedText, at: 0, expectedImage: firstImage))
        XCTAssertTrue(isAttachmentVisible(typedText, at: 3, expectedImage: secondImage))
    }

}

private extension AnimatableTypingTextModelTests {

    func isAttributedStringColorsCorrect(_ attributedString: NSAttributedString, visibleLength: Int) -> Bool {
        var isCorrect = true
        let range = NSRange(location: 0, length: attributedString.length)
        attributedString.enumerateAttribute(.foregroundColor, in: range, options: []) { value, range, _ in
            guard let color = value as? PlatformColor else {
                isCorrect = false
                return
            }
            if range.location < visibleLength {
                if color == .clear {
                    isCorrect = false
                }
            } else {
                if color != .clear {
                    isCorrect = false
                }
            }
        }
        return isCorrect
    }

    /// A hidden attachment is one whose `image` has been cleared while its `bounds`
    /// (and therefore its inline footprint) remain intact.
    func isAttachmentHidden(_ attributedString: NSAttributedString, at location: Int, expectedBounds: CGRect) -> Bool {
        guard location < attributedString.length,
              let attachment = attributedString.attribute(.attachment, at: location, effectiveRange: nil) as? NSTextAttachment else {
            return false
        }
        return attachment.image == nil && attachment.bounds == expectedBounds
    }

    /// A visible attachment is one whose `image` is the original image instance.
    func isAttachmentVisible(_ attributedString: NSAttributedString, at location: Int, expectedImage: PlatformImage) -> Bool {
        guard location < attributedString.length,
              let attachment = attributedString.attribute(.attachment, at: location, effectiveRange: nil) as? NSTextAttachment else {
            return false
        }
        return attachment.image === expectedImage
    }

    func makeTestImage() -> PlatformImage {
        #if canImport(UIKit)
        let size = CGSize(width: 1, height: 1)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        UIColor.black.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return image ?? UIImage()
        #else
        return NSImage(size: NSSize(width: 1, height: 1))
        #endif
    }

}
