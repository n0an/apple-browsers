//
//  SwipeTabsCoordinator.swift
//  DuckDuckGo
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

import UIKit
import Core
import BrowserServicesKit
import AIChat

class SwipeTabsCoordinator: NSObject {
    
    static let tabGap: CGFloat = 10
    
    // Set by refresh function
    weak var tabsModel: TabsModelManaging!
    
    weak var coordinator: MainViewCoordinator!
    weak var tabPreviewsSource: TabPreviewsSource!
    weak var appSettings: AppSettings!
    private let omnibarDependencies: OmnibarDependencyProvider

    let selectTab: (Tab) -> Void
    let newTab: () -> Void
    let onSwipeStarted: () -> Void
    let shouldUseToolbarSwipe: () -> Bool
    let isUnifiedInputToggleEnabled: () -> Bool

    private var toolbarPanGestureRecognizer: UIPanGestureRecognizer?
    private var toolbarSwipeStartIndex: Int?
    private var toolbarSwipeStartContentOffset: CGPoint?
    private var toolbarSwipeCompletion: ToolbarSwipeCompletion?
    private var toolbarSwipeChromeState: ToolbarSwipeChromeState?
    private weak var toolbarSwipeChromeContainer: UIView?
    private weak var toolbarSwipeCurrentChromeView: UIView?
    private weak var toolbarSwipeTargetChromeView: UIView?
    private weak var toolbarSwipeCurrentHeaderView: UIView?
    private weak var toolbarSwipeTargetHeaderView: UIView?
    private var toolbarSwipeChromeViewControllers: [UIViewController] = []

    private static let toolbarSwipeCompletionDistanceRatio: CGFloat = 0.33
    private static let toolbarSwipeCompletionVelocity: CGFloat = 500
    
    let feedbackGenerator: UISelectionFeedbackGenerator = {
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        return generator
    }()
    
    var isEnabled = false {
        didSet {
            if !isEnabled {
                state = .idle
                toolbarSwipeStartIndex = nil
                toolbarSwipeStartContentOffset = nil
                toolbarSwipeCompletion = nil
                restoreToolbarSwipeChrome()
            }
            updateInteractionMode()
            updateLayout()
            collectionView.reloadData()
        }
    }
    
    var collectionView: MainViewFactory.NavigationBarCollectionView {
        coordinator.navigationBarCollectionView
    }

    init(coordinator: MainViewCoordinator,
         tabPreviewsSource: TabPreviewsSource,
         appSettings: AppSettings,
         omnibarDependencies: OmnibarDependencyProvider,
         selectTab: @escaping (Tab) -> Void,
         newTab: @escaping () -> Void,
         shouldUseToolbarSwipe: @escaping () -> Bool,
         isUnifiedInputToggleEnabled: @escaping () -> Bool,
         onSwipeStarted: @escaping () -> Void) {
        
        self.coordinator = coordinator
        self.tabPreviewsSource = tabPreviewsSource
        self.appSettings = appSettings
        self.omnibarDependencies = omnibarDependencies
        self.selectTab = selectTab
        self.newTab = newTab
        self.shouldUseToolbarSwipe = shouldUseToolbarSwipe
        self.isUnifiedInputToggleEnabled = isUnifiedInputToggleEnabled
        self.onSwipeStarted = onSwipeStarted
                
        super.init()
        
        collectionView.register(OmniBarCell.self, forCellWithReuseIdentifier: Constant.omniBarReuseIdentifier)
        collectionView.register(OmniBarCell.self, forCellWithReuseIdentifier: Constant.templateReuseIdentifier)
        collectionView.isPagingEnabled = true
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.decelerationRate = .fast
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        installToolbarSwipeGesture()

        updateInteractionMode()
        updateLayout()
    }
    
    enum State {
        
        case idle
        case starting(CGPoint)
        case swiping(CGPoint, FloatingPointSign)
        
        var isIdle: Bool {
            if case .idle = self {
                return true
            }

            return false
        }

    }
    
    var state: State = .idle
    
    weak var preview: UIView?
    weak var currentView: UIView?

    private var omniBarHeight: CGFloat {
        DefaultOmniBarView.expectedHeight
    }

    func invalidateLayout() {
        updateLayout()
        scrollToCurrent()

        collectionView.reloadData()
        collectionView.layoutIfNeeded()
    }

    private func updateLayout() {
        let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout
        layout?.itemSize = CGSize(width: coordinator.superview.frame.size.width, height: omniBarHeight)
        layout?.minimumLineSpacing = 0
        layout?.minimumInteritemSpacing = 0
        layout?.scrollDirection = .horizontal
        layout?.invalidateLayout()
    }

    private func scrollToCurrent() {
        guard isEnabled, let index = tabsModel.currentIndex else { return }
        let targetOffset = collectionView.frame.width * CGFloat(index)

        guard targetOffset != collectionView.contentOffset.x else {
            return
        }
        
        let indexPath = IndexPath(row: index, section: 0)
        guard indexPath.row < collectionView.numberOfItems(inSection: 0) else {
            assertionFailure("target row is equal to or greater than the number of items in the collection view")
            return
        }
        self.collectionView.scrollToItem(at: indexPath,
                                         at: .centeredHorizontally,
                                         animated: false)
    }

    private struct Constant {
        static let omniBarReuseIdentifier = "omniBar"
        static let templateReuseIdentifier = "template"
    }

    private enum ToolbarSwipeCompletion {
        case cancel
        case select(Int)
    }

    private struct ToolbarSwipeChromeState {
        let navigationBarCollectionAlpha: CGFloat
        let navigationBarCollectionUserInteractionEnabled: Bool
        let unifiedToggleInputAlpha: CGFloat
        let unifiedToggleInputHidden: Bool
        let aiChatHeaderAlpha: CGFloat
        let aiChatHeaderHidden: Bool
    }

    private func installToolbarSwipeGesture() {
        let gestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handleToolbarPan(_:)))
        gestureRecognizer.delegate = self
        coordinator.toolbar.addGestureRecognizer(gestureRecognizer)
        toolbarPanGestureRecognizer = gestureRecognizer
    }

    private func updateInteractionMode() {
        collectionView.isScrollEnabled = isEnabled && !shouldUseToolbarSwipe()
        toolbarPanGestureRecognizer?.isEnabled = isEnabled && shouldUseToolbarSwipe()
    }
}

// MARK: UICollectionViewDelegate
extension SwipeTabsCoordinator: UICollectionViewDelegate {
    
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
         
        switch state {
        case .idle: break
            
        case .starting(let startPosition):
            let offset = startPosition.x - scrollView.contentOffset.x
            updateSwipe(offset: offset, startPosition: startPosition)

        case .swiping(let startPosition, _):
            let offset = startPosition.x - scrollView.contentOffset.x
            updateSwipe(offset: offset, startPosition: startPosition)
        }
    }

    private func updateSwipe(offset: CGFloat, startPosition: CGPoint) {
        switch state {
        case .idle:
            break

        case .starting:
            prepareCurrentView()
            preparePreview(offset)
            prepareToolbarSwipeChromePreview(offset: offset)
            state = .swiping(startPosition, offset.sign)
            onSwipeStarted()

        case .swiping(_, let sign):
            if offset.sign == sign {
                let modifier = sign == .plus ? -1.0 : 1.0
                swipePreviewProportionally(offset: offset, modifier: modifier)
                swipeCurrentViewProportionally(offset: offset)
                swipeToolbarChromePreviews(offset: offset, modifier: modifier)
                currentView?.transform.tx = offset
            } else {
                cleanUpViews()
                cleanUpToolbarSwipeChromePreview()
                state = .starting(startPosition)
            }
        }
    }
    
    private func swipeCurrentViewProportionally(offset: CGFloat) {
        currentView?.transform.tx = offset
    }
    
    private func swipePreviewProportionally(offset: CGFloat, modifier: CGFloat) {
        let width = coordinator.contentContainer.frame.width
        let percent = offset / width
        let swipeWidth = width + Self.tabGap
        let x = (swipeWidth * percent) + (Self.tabGap * modifier)
        preview?.transform.tx = x
    }
    
    private func prepareCurrentView() {
        
        if !coordinator.logoContainer.isHidden {
            currentView = coordinator.logoContainer
        } else {
            currentView = coordinator.contentContainer.subviews.last
        }
    }
    
    private func preparePreview(_ offset: CGFloat) {
        guard let index = tabsModel.currentIndex else {
            return
        }
        let modifier = (offset > 0 ? -1 : 1)
        let nextIndex = index + modifier
        
        guard tabsModel.tabs.indices.contains(nextIndex) || tabsModel.tabs.last?.link != nil else {
            return
        }
        
        let targetSize = coordinator.contentContainer.frame.size
        var height = targetSize.height

        let tab = tabsModel.get(tabAt: nextIndex)
        if let tab, let image = tabPreviewsSource.preview(for: tab) {
            createPreviewFromImage(image)
            if effectiveAddressBarPosition(for: tab).isBottom,
               tab.link != nil,
               let collectionView = coordinator.navigationBarContainer.subviews.first as? UICollectionView {
                // Adjust the preview height to account for the omnibar at the bottom
                // When the omnibar is at the bottom, the webview content extends underneath it
                // We need to subtract the omnibar height from the total height to get the visible content area
                // Note: We use the collectionView's height directly instead of navigationBarContainer.height
                // because the container height can change when the keyboard appears
                height = targetSize.height - collectionView.frame.size.height
            }
            preview?.frame = CGRect(x: 0, y: 0, width: targetSize.width, height: height)
        } else if tab?.link == nil {
            let targetFrame = CGRect(origin: .zero, size: coordinator.contentContainer.frame.size)
            createPreviewFromLogoContainerWithSize(targetFrame.size)
            preview?.frame = targetFrame
        }

        preview?.frame.origin.x = coordinator.contentContainer.frame.width * CGFloat(modifier)
    }
    
    private func createPreviewFromImage(_ image: UIImage) {
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFill
        coordinator.contentContainer.addSubview(imageView)
        preview = imageView
    }
    
    private func createPreviewFromLogoContainerWithSize(_ size: CGSize) {
        let origin = coordinator.contentContainer.convert(CGPoint.zero, to: coordinator.logoContainer)
        let snapshotFrame = CGRect(origin: origin, size: size)
        let isHidden = coordinator.logoContainer.isHidden
        coordinator.logoContainer.isHidden = false
        if let snapshotView = coordinator.logoContainer.resizableSnapshotView(from: snapshotFrame,
                                                                              afterScreenUpdates: true,
                                                                              withCapInsets: .zero) {
            coordinator.contentContainer.addSubview(snapshotView)
            preview = snapshotView
        }
        coordinator.logoContainer.isHidden = isHidden
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        switch state {
        case .idle:
            state = .starting(scrollView.contentOffset)

        default: break
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard !state.isIdle else {
            return
        }

        defer {
            cleanUpViews()
            state = .idle
        }
        
        let point = CGPoint(x: coordinator.navigationBarCollectionView.bounds.midX,
                            y: coordinator.navigationBarCollectionView.bounds.midY)
        
        guard let index = coordinator.navigationBarCollectionView.indexPathForItem(at: point)?.row else {
            assertionFailure("invalid index")
            return
        }
        feedbackGenerator.selectionChanged()
        if index >= tabsModel.count {
            newTab()
        } else {
            if let tab = tabsModel.get(tabAt: index) {
                selectTab(tab)
            }
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard let toolbarSwipeCompletion else { return }

        switch toolbarSwipeCompletion {
        case .cancel:
            cleanUpToolbarSwipe(restoringChrome: true)
        case .select(let index):
            cleanUpToolbarSwipe(restoringChrome: shouldRestoreToolbarSwipeChrome(afterSelecting: index))
            feedbackGenerator.selectionChanged()
            if index >= tabsModel.count {
                newTab()
            } else if let tab = tabsModel.get(tabAt: index) {
                selectTab(tab)
            }
        }
    }

    private func cleanUpViews() {
        currentView?.transform = .identity
        currentView = nil
        preview?.removeFromSuperview()
    }

}

extension SwipeTabsCoordinator: UIGestureRecognizerDelegate {

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let toolbarPanGestureRecognizer,
              gestureRecognizer === toolbarPanGestureRecognizer,
              let panGestureRecognizer = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }

        guard isToolbarSwipeAvailable,
              state.isIdle,
              let currentIndex = tabsModel?.currentIndex else {
            return false
        }

        let velocity = panGestureRecognizer.velocity(in: coordinator.toolbar)
        guard abs(velocity.x) > abs(velocity.y) else {
            return false
        }

        if velocity.x < 0 {
            return canSwipeToIndex(currentIndex + 1)
        } else if velocity.x > 0 {
            return canSwipeToIndex(currentIndex - 1)
        } else {
            return false
        }
    }

    private var isToolbarSwipeAvailable: Bool {
        guard isEnabled,
              tabsModel != nil,
              shouldUseToolbarSwipe(),
              !coordinator.toolbar.isHidden,
              coordinator.toolbar.alpha > 0.99 else {
            return false
        }

        return true
    }

    @objc private func handleToolbarPan(_ gestureRecognizer: UIPanGestureRecognizer) {
        let offset = gestureRecognizer.translation(in: coordinator.toolbar).x

        switch gestureRecognizer.state {
        case .began:
            guard let currentIndex = tabsModel?.currentIndex else {
                return
            }
            let startContentOffset = collectionView.contentOffset
            state = .starting(startContentOffset)
            toolbarSwipeStartIndex = currentIndex
            toolbarSwipeStartContentOffset = startContentOffset
            toolbarSwipeCompletion = nil
            prepareToolbarSwipeChrome()

        case .changed:
            updateCollectionViewForToolbarSwipe(offset: offset)

        case .ended:
            finishToolbarSwipe(offset: offset, velocity: gestureRecognizer.velocity(in: coordinator.toolbar).x)

        case .cancelled, .failed:
            cancelToolbarSwipe(offset: offset)

        default:
            break
        }
    }

    private func finishToolbarSwipe(offset: CGFloat, velocity: CGFloat) {
        guard let startContentOffset = toolbarSwipeStartContentOffset else {
            cancelToolbarSwipe(offset: offset)
            return
        }

        if let targetIndex = targetIndexForToolbarSwipe(offset: offset, velocity: velocity) {
            animateToolbarSwipe(toContentOffsetX: contentOffsetX(for: targetIndex), completion: .select(targetIndex))
        } else {
            animateToolbarSwipe(toContentOffsetX: startContentOffset.x, completion: .cancel)
        }
    }

    private func cancelToolbarSwipe(offset: CGFloat) {
        guard let startContentOffset = toolbarSwipeStartContentOffset,
              collectionView.contentOffset.x != startContentOffset.x else {
            cleanUpToolbarSwipe(restoringChrome: true)
            return
        }

        animateToolbarSwipe(toContentOffsetX: startContentOffset.x, completion: .cancel)
    }

    private func cleanUpToolbarSwipe(restoringChrome: Bool) {
        cleanUpViews()
        cleanUpToolbarSwipeChromePreview()
        if restoringChrome {
            restoreToolbarSwipeChrome()
        } else {
            toolbarSwipeChromeState = nil
        }
        toolbarSwipeStartIndex = nil
        toolbarSwipeStartContentOffset = nil
        toolbarSwipeCompletion = nil
        state = .idle
    }

    private func shouldRestoreToolbarSwipeChrome(afterSelecting index: Int) -> Bool {
        guard let tab = tabsModel.get(tabAt: index) else { return true }
        return !shouldUseToolbarSwipe() || !tab.isAITab
    }

    private func prepareToolbarSwipeChrome() {
        guard toolbarSwipeChromeState == nil else { return }

        toolbarSwipeChromeState = ToolbarSwipeChromeState(
            navigationBarCollectionAlpha: collectionView.alpha,
            navigationBarCollectionUserInteractionEnabled: collectionView.isUserInteractionEnabled,
            unifiedToggleInputAlpha: coordinator.unifiedToggleInputContainer.alpha,
            unifiedToggleInputHidden: coordinator.unifiedToggleInputContainer.isHidden,
            aiChatHeaderAlpha: coordinator.aiChatTabChatHeaderContainer.alpha,
            aiChatHeaderHidden: coordinator.aiChatTabChatHeaderContainer.isHidden
        )
        collectionView.alpha = 0
        collectionView.isUserInteractionEnabled = false
        coordinator.unifiedToggleInputContainer.alpha = 0
        coordinator.aiChatTabChatHeaderContainer.isHidden = true
    }

    private func restoreToolbarSwipeChrome() {
        guard let toolbarSwipeChromeState else { return }

        collectionView.alpha = toolbarSwipeChromeState.navigationBarCollectionAlpha
        collectionView.isUserInteractionEnabled = toolbarSwipeChromeState.navigationBarCollectionUserInteractionEnabled
        coordinator.unifiedToggleInputContainer.alpha = toolbarSwipeChromeState.unifiedToggleInputAlpha
        coordinator.unifiedToggleInputContainer.isHidden = toolbarSwipeChromeState.unifiedToggleInputHidden
        coordinator.aiChatTabChatHeaderContainer.alpha = toolbarSwipeChromeState.aiChatHeaderAlpha
        coordinator.aiChatTabChatHeaderContainer.isHidden = toolbarSwipeChromeState.aiChatHeaderHidden
        self.toolbarSwipeChromeState = nil
    }

    private func prepareToolbarSwipeChromePreview(offset: CGFloat) {
        guard toolbarSwipeChromeContainer == nil,
              let currentIndex = tabsModel.currentIndex else {
            return
        }

        let modifier = offset > 0 ? -1 : 1
        let targetIndex = currentIndex + modifier
        guard canSwipeToIndex(targetIndex) else { return }

        let currentTab = tabsModel.get(tabAt: currentIndex)
        let targetTab = tabsModel.get(tabAt: targetIndex)
        let container = UIView(frame: coordinator.superview.bounds)
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coordinator.superview.addSubview(container)

        let currentChromeView = makeChromePreviewView(for: currentTab, usingCurrentChrome: true)
        let targetChromeView = makeChromePreviewView(for: targetTab, usingCurrentChrome: false)
        currentChromeView.frame = chromePreviewFrame(for: currentTab)
        targetChromeView.frame = chromePreviewFrame(for: targetTab)
        targetChromeView.transform.tx = coordinator.superview.bounds.width * CGFloat(modifier)
        let currentHeaderView = makeHeaderPreviewView(for: currentTab)
        let targetHeaderView = makeHeaderPreviewView(for: targetTab)
        currentHeaderView?.frame = headerPreviewFrame()
        targetHeaderView?.frame = headerPreviewFrame()
        targetHeaderView?.transform.tx = coordinator.superview.bounds.width * CGFloat(modifier)

        container.addSubview(currentChromeView)
        container.addSubview(targetChromeView)
        if let currentHeaderView {
            container.addSubview(currentHeaderView)
        }
        if let targetHeaderView {
            container.addSubview(targetHeaderView)
        }
        completeToolbarSwipeChromeViewControllerContainment()

        toolbarSwipeChromeContainer = container
        toolbarSwipeCurrentChromeView = currentChromeView
        toolbarSwipeTargetChromeView = targetChromeView
        toolbarSwipeCurrentHeaderView = currentHeaderView
        toolbarSwipeTargetHeaderView = targetHeaderView
    }

    private func makeChromePreviewView(for tab: Tab?, usingCurrentChrome: Bool) -> UIView {
        if tab?.isAITab == true {
            return makeUnifiedInputChromePreview()
        }

        if usingCurrentChrome,
           let snapshot = coordinator.omniBar.barView.snapshotView(afterScreenUpdates: false) {
            return snapshot
        }

        return makeOmniBarChromePreview(for: tab)
    }

    private func makeHeaderPreviewView(for tab: Tab?) -> UIView? {
        guard tab?.isAITab == true else { return nil }
        return snapshotAIChatHeaderView()
    }

    private func makeUnifiedInputChromePreview() -> UIView {
        let controller = UnifiedToggleInputViewController(isToggleEnabled: isUnifiedInputToggleEnabled())
        addToolbarSwipeChromeViewController(controller)
        controller.updateToggleEnabled(isUnifiedInputToggleEnabled())
        controller.apply(UTIViewConfig(
            isExpanded: false,
            cardPosition: .bottom,
            usesOmnibarMargins: false,
            isToolbarSubmitHidden: true,
            inactiveAppearance: false,
            inputMode: .aiChat,
            isTopBarPosition: false
        ), animated: false)
        controller.deactivateInput()
        controller.isCustomizeResponsesButtonHidden = false
        return controller.view
    }

    private func makeOmniBarChromePreview(for tab: Tab?) -> UIView {
        let controller = OmniBarFactory.createOmniBarViewController(with: omnibarDependencies)
        let url = tab?.link?.url
        addToolbarSwipeChromeViewController(controller)

        controller.showSeparator()
        controller.adjust(for: appSettings.currentAddressBarPosition)

        if let url {
            controller.startBrowsing()
            controller.resetPrivacyIcon(for: url)
        } else {
            controller.stopBrowsing()
        }

        controller.setSelectedTextEntryMode(tab?.preferredTextEntryMode ?? .search)
        controller.refreshText(forUrl: url, forceFullURL: appSettings.showFullSiteAddress)
        return controller.barView
    }

    private func addToolbarSwipeChromeViewController(_ controller: UIViewController) {
        if let parentController = coordinator.parentController {
            parentController.addChild(controller)
        }
        toolbarSwipeChromeViewControllers.append(controller)
    }

    private func completeToolbarSwipeChromeViewControllerContainment() {
        guard let parentController = coordinator.parentController else { return }
        toolbarSwipeChromeViewControllers.forEach {
            $0.didMove(toParent: parentController)
        }
    }

    private func chromePreviewFrame(for tab: Tab?) -> CGRect {
        coordinator.superview.layoutIfNeeded()
        let width = coordinator.superview.bounds.width
        let height = omniBarHeight
        let y: CGFloat

        switch effectiveAddressBarPosition(for: tab) {
        case .top:
            y = coordinator.superview.safeAreaLayoutGuide.layoutFrame.minY
        case .bottom:
            y = coordinator.toolbar.frame.minY - height
        }

        return CGRect(x: 0, y: y, width: width, height: height)
    }

    private func headerPreviewFrame() -> CGRect {
        coordinator.superview.layoutIfNeeded()
        return coordinator.aiChatTabChatHeaderContainer?.frame ?? .zero
    }

    private func snapshotAIChatHeaderView() -> UIView? {
        guard let headerContainer = coordinator.aiChatTabChatHeaderContainer else {
            return nil
        }
        let wasHidden = headerContainer.isHidden
        let previousAlpha = headerContainer.alpha

        if wasHidden {
            headerContainer.isHidden = false
        }
        headerContainer.alpha = 1
        coordinator.superview.layoutIfNeeded()

        let snapshot = headerContainer.snapshotView(afterScreenUpdates: true)

        headerContainer.alpha = previousAlpha
        headerContainer.isHidden = wasHidden

        return snapshot
    }

    private func effectiveAddressBarPosition(for tab: Tab?) -> AddressBarPosition {
        if tab?.isAITab == true && shouldUseToolbarSwipe() {
            return .bottom
        }
        return appSettings.currentAddressBarPosition
    }

    private func swipeToolbarChromePreviews(offset: CGFloat, modifier: CGFloat) {
        let width = coordinator.superview.bounds.width
        toolbarSwipeCurrentChromeView?.transform.tx = offset
        toolbarSwipeTargetChromeView?.transform.tx = (width * modifier) + offset
        toolbarSwipeCurrentHeaderView?.transform.tx = offset
        toolbarSwipeTargetHeaderView?.transform.tx = (width * modifier) + offset
    }

    private func cleanUpToolbarSwipeChromePreview() {
        toolbarSwipeChromeContainer?.removeFromSuperview()
        toolbarSwipeChromeContainer = nil
        toolbarSwipeCurrentChromeView = nil
        toolbarSwipeTargetChromeView = nil
        toolbarSwipeCurrentHeaderView = nil
        toolbarSwipeTargetHeaderView = nil
        toolbarSwipeChromeViewControllers.forEach {
            $0.willMove(toParent: nil)
            $0.view.removeFromSuperview()
            $0.removeFromParent()
        }
        toolbarSwipeChromeViewControllers.removeAll()
    }

    private func updateCollectionViewForToolbarSwipe(offset: CGFloat) {
        guard let startContentOffset = toolbarSwipeStartContentOffset else {
            return
        }

        let contentOffsetX = boundedContentOffsetX(startContentOffset.x - offset)
        guard collectionView.contentOffset.x != contentOffsetX else {
            return
        }

        collectionView.contentOffset.x = contentOffsetX
    }

    private func targetIndexForToolbarSwipe(offset: CGFloat, velocity: CGFloat) -> Int? {
        guard let startIndex = toolbarSwipeStartIndex else { return nil }

        let width = coordinator.contentContainer.frame.width
        guard width > 0 else { return nil }

        let distanceThreshold = width * Self.toolbarSwipeCompletionDistanceRatio
        let direction: Int?
        if abs(velocity) >= Self.toolbarSwipeCompletionVelocity {
            direction = velocity < 0 ? 1 : -1
        } else if abs(offset) >= distanceThreshold {
            direction = offset < 0 ? 1 : -1
        } else {
            direction = nil
        }

        guard let direction else { return nil }
        let targetIndex = startIndex + direction
        guard canSwipeToIndex(targetIndex) else { return nil }
        return targetIndex
    }

    private func canSwipeToIndex(_ index: Int) -> Bool {
        tabsModel.tabs.indices.contains(index) || (index == tabsModel.count && tabsModel.tabs.last?.link != nil)
    }

    private func contentOffsetX(for index: Int) -> CGFloat {
        collectionView.frame.width * CGFloat(index)
    }

    private func boundedContentOffsetX(_ contentOffsetX: CGFloat) -> CGFloat {
        max(0, min(contentOffsetX, maximumContentOffsetX))
    }

    private var maximumContentOffsetX: CGFloat {
        guard collectionView.numberOfItems(inSection: 0) > 0 else {
            return 0
        }

        return contentOffsetX(for: collectionView.numberOfItems(inSection: 0) - 1)
    }

    private func animateToolbarSwipe(toContentOffsetX contentOffsetX: CGFloat, completion: ToolbarSwipeCompletion) {
        let targetContentOffset = CGPoint(x: boundedContentOffsetX(contentOffsetX), y: collectionView.contentOffset.y)
        toolbarSwipeCompletion = completion

        guard collectionView.contentOffset != targetContentOffset else {
            scrollViewDidEndScrollingAnimation(collectionView)
            return
        }

        collectionView.setContentOffset(targetContentOffset, animated: true)
    }
}

// MARK: Public Interface
extension SwipeTabsCoordinator {

    func refresh(tabsModel: TabsModelManaging, scrollToSelected: Bool = false) {
        self.tabsModel = tabsModel
        updateInteractionMode()
        coordinator.navigationBarCollectionView.reloadData()
        
        updateLayout()
        
        if scrollToSelected {
            scrollToCurrent()
        }
    }
    
    func addressBarPositionChanged(isTop: Bool) {
        if isTop {
            collectionView.horizontalScrollIndicatorInsets.bottom = -1.5
            collectionView.hitTestInsets.top = -12
            collectionView.hitTestInsets.bottom = 0
        } else {
            collectionView.horizontalScrollIndicatorInsets.bottom = collectionView.frame.height - 7.5
            collectionView.hitTestInsets.top = 0
            collectionView.hitTestInsets.bottom = -12
        }
    }
    
}

// MARK: UICollectionViewDataSource
extension SwipeTabsCoordinator: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard isEnabled else { return 1 }
        let extras = tabsModel.tabs.last?.link != nil ? 1 : 0 // last tab is not a home page, so let's add one
        let count = tabsModel.count + extras
        return count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let isCurrentTab = tabsModel.currentIndex == indexPath.row || !isEnabled
        let reuseIdentifier = isCurrentTab ? Constant.omniBarReuseIdentifier : Constant.templateReuseIdentifier

        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: reuseIdentifier, for: indexPath) as? OmniBarCell else {
            fatalError("Not \(OmniBarCell.self)")
        }

        let tab = tabsModel.get(tabAt: indexPath.row)
        if isCurrentTab {
            cell.setOmniBar(coordinator.omniBar)
        } else {
            configureOmniBarPreview(in: cell, for: tab)
        }

        cell.setNeedsUpdateConstraints()

        return cell
    }

    private func configureOmniBarPreview(in cell: OmniBarCell, for tab: Tab?) {
        let url = tab?.link?.url
        let controller = cell.controller ?? OmniBarFactory.createOmniBarViewController(with: omnibarDependencies)

        let didAddController: Bool
        if let parentController = coordinator.parentController, controller.parent == nil {
            parentController.addChild(controller)
            didAddController = true
        } else {
            didAddController = false
        }

        cell.setOmniBar(controller)

        cell.omniBar?.showSeparator()
        cell.omniBar?.adjust(for: appSettings.currentAddressBarPosition)

        if tab?.isAITab == true {
            cell.omniBar?.enterAIChatMode()
        } else if let url {
            cell.omniBar?.startBrowsing()
            cell.omniBar?.resetPrivacyIcon(for: url)
            cell.omniBar?.setSelectedTextEntryMode(tab?.preferredTextEntryMode ?? .search)
        } else {
            cell.omniBar?.stopBrowsing()
            cell.omniBar?.setSelectedTextEntryMode(tab?.preferredTextEntryMode ?? .search)
        }

        cell.omniBar?.refreshText(forUrl: url, forceFullURL: appSettings.showFullSiteAddress)

        if didAddController {
            controller.didMove(toParent: coordinator.parentController)
        }
        cell.controller = controller
    }
}

class OmniBarCell: UICollectionViewCell {

    weak var coordinator: MainViewCoordinator?
    var controller: OmniBarViewController?

    weak var omniBar: OmniBar? {
        willSet {
            guard omniBar !== newValue else { return }
            omniBar?.barView.removeFromSuperview()
        }
        didSet {
            guard let omniBarView = omniBar?.barView else { return }
            installHostedView(omniBarView)
        }
    }

    func setOmniBar(_ omniBar: OmniBar?) {
        self.omniBar = omniBar
    }

    private func installHostedView(_ view: UIView) {
        guard view.superview !== self else { return }

        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)

        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Forwards an overflow point to the omnibar view for hit testing.
    /// Supports the iPad expanded search area which extends below the cell's bounds.
    private func omniBarOverflowHitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard point.y >= bounds.maxY, let omniBarView = omniBar?.barView else { return nil }
        let localPoint = omniBarView.convert(point, from: self)
        return omniBarView.hitTest(localPoint, with: event)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) || omniBarOverflowHitTest(point, with: event) != nil
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        super.hitTest(point, with: event) ?? omniBarOverflowHitTest(point, with: event)
    }

    deinit {
        controller?.removeFromParent()
        controller = nil
    }
}
