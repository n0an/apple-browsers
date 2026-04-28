//
//  MockNewAddressBarPickerDisplayValidator.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import Foundation
@testable import DuckDuckGo

final class MockNewAddressBarPickerDisplayValidator: NewAddressBarPickerDisplayValidating {
    private let shouldDisplayPicker: Bool
    private let displaysRefreshedUX: Bool
    var didCallShouldDisplayNewAddressBarPicker = false

    init(shouldDisplayPicker: Bool, shouldDisplayRefreshedUX: Bool = true) {
        self.shouldDisplayPicker = shouldDisplayPicker
        self.displaysRefreshedUX = shouldDisplayRefreshedUX
    }

    func shouldDisplayNewAddressBarPicker() -> Bool {
        didCallShouldDisplayNewAddressBarPicker = true
        return shouldDisplayPicker
    }

    func shouldDisplayRefreshedUX() -> Bool {
        displaysRefreshedUX
    }
}
