//
//  TabBarController.swift
//  Aidoku
//
//  Created by Skitty on 7/26/25.
//

import Combine
import SwiftUI

class TabBarController: UITabBarController {
    private struct DrawerDestination {
        let title: String
        let symbol: String
    }

    private let drawerDestinations = [
        DrawerDestination(title: NSLocalizedString("LIBRARY"), symbol: "books.vertical.fill"),
        DrawerDestination(
            title: NSLocalizedString(
                "RECENT_UPDATES",
                value: "Recent Updates",
                comment: "Recent updates drawer destination"
            ),
            symbol: "bell.fill"
        ),
        DrawerDestination(
            title: NSLocalizedString(
                "READING_HISTORY",
                value: "Reading History",
                comment: "Reading history drawer destination"
            ),
            symbol: "clock.fill"
        ),
        DrawerDestination(title: NSLocalizedString("BROWSE"), symbol: "globe"),
        DrawerDestination(
            title: NSLocalizedString(
                "EXTENSIONS",
                value: "Extensions",
                comment: "Extensions drawer destination"
            ),
            symbol: "shippingbox.fill"
        ),
        DrawerDestination(
            title: NSLocalizedString("DOWNLOAD_QUEUE"),
            symbol: "arrow.down.circle.fill"
        ),
        DrawerDestination(title: NSLocalizedString("SETTINGS"), symbol: "gear"),
        DrawerDestination(title: "For You", symbol: "sparkles")
    ]

    private var originalFrame: CGRect = .zero
    private var shrunkFrame: CGRect = .zero
    private var cancellables: [AnyCancellable] = []

    private var settingsPath: NavigationCoordinator?
    private var drawerControllers: [UIViewController] = []
    private var selectedDrawerIndex = 0
    private var previousSelectedIndex: Int?
    private var drawerLeadingConstraint: NSLayoutConstraint?
    private var drawerButtons: [UIButton] = []
    private weak var drawerHeaderView: UIView?
    private var isDrawerOpen = false

    private lazy var drawerBackdrop: UIControl = {
        let view = UIControl()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        view.alpha = 0
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        view.addTarget(self, action: #selector(closeDrawer), for: .touchUpInside)
        return view
    }()

    private lazy var drawerView: UIView = {
        let view = UIView()
        view.backgroundColor = .systemBackground
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.28
        view.layer.shadowRadius = 12
        view.layer.shadowOffset = CGSize(width: 4, height: 0)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var libraryProgressView = CircularProgressView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))

    private lazy var libraryRefreshTitleLabel: UILabel = {
        let label = UILabel()
        label.text = NSLocalizedString("REFRESHING_LIBRARY")
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        return label
    }()

    private lazy var libraryRefreshDetailLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .secondaryLabel
        label.adjustsFontForContentSizeCategory = true
        return label
    }()

    private lazy var libraryRefreshAccessory: UIView = {
        let view = UIView()

        let labelStack = UIStackView(arrangedSubviews: [
            libraryRefreshTitleLabel,
            libraryRefreshDetailLabel
        ])
        labelStack.axis = .vertical
        labelStack.alignment = .leading
        labelStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(labelStack)

        libraryProgressView.radius = 12
        libraryProgressView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(libraryProgressView)

        if #unavailable(iOS 26) {
            // add styling for older versions without the bottom accessory view
            let backgroundView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
            backgroundView.layer.cornerRadius = 48 / 2
            backgroundView.layer.borderColor = UIColor.quaternarySystemFill.cgColor
            backgroundView.layer.borderWidth = 1
            backgroundView.clipsToBounds = true
            backgroundView.translatesAutoresizingMaskIntoConstraints = false
            view.insertSubview(backgroundView, at: 0)

            NSLayoutConstraint.activate([
                backgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                backgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                backgroundView.topAnchor.constraint(equalTo: view.topAnchor),
                backgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
        }

        NSLayoutConstraint.activate([
            labelStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            labelStack.trailingAnchor.constraint(equalTo: libraryProgressView.leadingAnchor, constant: -16),
            labelStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            libraryProgressView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            libraryProgressView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            libraryProgressView.widthAnchor.constraint(equalToConstant: 20),
            libraryProgressView.heightAnchor.constraint(equalToConstant: 20)
        ])

        return view
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.tintColor = AppAccentColor.uiColor
        RecomAccount.launchSync()

        let libraryViewController = NavigationController(rootViewController: LibraryViewController())
        let browseViewController = NavigationController(rootViewController: BrowseViewController())

        let updatesViewController = makeMangaUpdatesViewController()

        let historyPath = NavigationCoordinator(rootViewController: nil)
        let historyHostingController = UIHostingController(
            rootView: HistoryView()
                .environmentObject(historyPath)
                .appTheme()
        )
        historyPath.rootViewController = historyHostingController
        let historyViewController = NavigationController(rootViewController: historyHostingController)

        let extensionsPath = NavigationCoordinator(rootViewController: nil)
        let extensionsHostingController = UIHostingController(
            rootView: ExtensionManagementView()
                .environmentObject(extensionsPath)
                .appTheme()
        )
        extensionsPath.rootViewController = extensionsHostingController
        let extensionsViewController = NavigationController(
            rootViewController: extensionsHostingController
        )

        let downloadQueueHostingController = UIHostingController(
            rootView: DownloadQueueView(embeddedInNavigationController: true)
                .appTheme()
        )
        let downloadQueueViewController = NavigationController(
            rootViewController: downloadQueueHostingController
        )

        let settingsPath = NavigationCoordinator(rootViewController: nil)
        let settingsHostingController = UIHostingController(
            rootView: SettingsView()
                .environmentObject(settingsPath)
                .appTheme()
        )
        let settingsViewController = NavigationController(
            rootViewController: settingsHostingController
        )
        settingsViewController.navigationBar.prefersLargeTitles = true
        settingsPath.rootViewController = settingsViewController
        self.settingsPath = settingsPath

        libraryViewController.navigationBar.prefersLargeTitles = true
        updatesViewController.navigationBar.prefersLargeTitles = true
        browseViewController.navigationBar.prefersLargeTitles = true
        historyViewController.navigationBar.prefersLargeTitles = true
        extensionsViewController.navigationBar.prefersLargeTitles = true
        downloadQueueViewController.navigationBar.prefersLargeTitles = true

        let forYouViewController = NavigationController()
        let forYou = ForYouView { [weak forYouViewController] title in
            let search = SearchViewController()
            forYouViewController?.pushViewController(search, animated: true)
            search.search(title)
        }
        forYouViewController.setViewControllers(
            [UIHostingController(rootView: forYou.appTheme())], animated: false
        )
        forYouViewController.navigationBar.prefersLargeTitles = true

        let controllers = [
            libraryViewController,
            updatesViewController,
            historyViewController,
            browseViewController,
            extensionsViewController,
            downloadQueueViewController,
            settingsViewController,
            forYouViewController
        ]
        for (index, controller) in controllers.enumerated() {
            let destination = drawerDestinations[index]
            controller.tabBarItem = UITabBarItem(
                title: destination.title,
                image: UIImage(systemName: destination.symbol),
                tag: index
            )
            controller.viewControllers.first?.navigationItem.leftBarButtonItem =
                makeDrawerBarButtonItem()
        }
        drawerControllers = controllers
        controllers.forEach { $0.viewControllers.first?.navigationItem.leftBarButtonItem = nil }
        let moreView = RecomMoreView(
            onSelectDestination: { [weak self] index in
                self?.activateDrawerDestination(at: index)
            },
            onOpenCloudLibrary: { [weak self] in
                guard let self else { return }
                let cloud = CloudLibraryView { [weak self] title in
                    guard let self else { return }
                    let search = SearchViewController()
                    self.selectedViewController?.show(search, sender: nil)
                    search.search(title)
                }
                let hosting = UIHostingController(rootView: cloud.appTheme())
                (self.selectedViewController as? UINavigationController)?.pushViewController(hosting, animated: true)
            }
        )
        let moreHosting = UIHostingController(rootView: moreView.appTheme())
        moreHosting.title = "More"
        let moreViewController = NavigationController(rootViewController: moreHosting)
        moreViewController.navigationBar.prefersLargeTitles = true
        moreViewController.tabBarItem = UITabBarItem(title: "More", image: UIImage(systemName: "ellipsis"), tag: 8)
        setViewControllers([forYouViewController, libraryViewController, browseViewController, moreViewController], animated: false)

        let updateCount = UserDefaults.standard.integer(forKey: "Browse.updateCount")
        browseViewController.tabBarItem.badgeValue = updateCount > 0 ? String(updateCount) : nil

        NotificationCenter.default.publisher(for: .incognitoMode)
            .sink { [weak self] _ in
                self?.updateFrame(animated: true)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .accentColorSetting)
            .sink { [weak self] notification in
                let color = notification.object as? UIColor ?? AppAccentColor.uiColor
                self?.view.tintColor = color
                self?.drawerView.tintColor = color
                self?.drawerHeaderView?.backgroundColor = color
                self?.updateDrawerSelection()
            }
            .store(in: &cancellables)
    }

    private func configureDrawer() {
        view.addSubview(drawerBackdrop)
        view.addSubview(drawerView)

        let width = min(CGFloat(304), view.bounds.width - 56)
        let leading = drawerView.leadingAnchor.constraint(
            equalTo: view.leadingAnchor,
            constant: -width - 16
        )
        drawerLeadingConstraint = leading
        NSLayoutConstraint.activate([
            drawerBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            drawerBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            drawerBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
            drawerBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            leading,
            drawerView.topAnchor.constraint(equalTo: view.topAnchor),
            drawerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            drawerView.widthAnchor.constraint(equalToConstant: width)
        ])

        let header = UIView()
        header.backgroundColor = AppAccentColor.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        drawerView.addSubview(header)
        drawerHeaderView = header

        let appName = UILabel()
        appName.text = "Recomikku"
        appName.textColor = .white
        appName.font = .systemFont(ofSize: 24, weight: .medium)
        appName.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(appName)

        let subtitle = UILabel()
        subtitle.text = "Manga reader"
        subtitle.textColor = UIColor.white.withAlphaComponent(0.78)
        subtitle.font = .systemFont(ofSize: 14)
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(subtitle)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        drawerView.addSubview(stack)

        drawerButtons = drawerDestinations.enumerated().map { index, destination in
            var configuration = UIButton.Configuration.plain()
            configuration.title = destination.title
            configuration.image = UIImage(systemName: destination.symbol)
            configuration.imagePadding = 32
            configuration.contentInsets = .init(
                top: 0,
                leading: 16,
                bottom: 0,
                trailing: 16
            )
            let button = UIButton(configuration: configuration)
            button.tag = index
            button.contentHorizontalAlignment = .leading
            button.heightAnchor.constraint(equalToConstant: 48).isActive = true
            button.addTarget(
                self,
                action: #selector(selectDrawerDestination),
                for: .touchUpInside
            )
            stack.addArrangedSubview(button)
            return button
        }

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: drawerView.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: drawerView.trailingAnchor),
            header.topAnchor.constraint(equalTo: drawerView.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 168),
            appName.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            appName.bottomAnchor.constraint(equalTo: subtitle.topAnchor, constant: -4),
            subtitle.leadingAnchor.constraint(equalTo: appName.leadingAnchor),
            subtitle.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: drawerView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: drawerView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8)
        ])

        let edgePan = UIScreenEdgePanGestureRecognizer(
            target: self,
            action: #selector(handleEdgePan)
        )
        edgePan.edges = .left
        view.addGestureRecognizer(edgePan)

        let closeSwipe = UISwipeGestureRecognizer(
            target: self,
            action: #selector(handleDrawerCloseSwipe)
        )
        closeSwipe.direction = .left
        // Attach this to the drawer itself. A recognizer on the backdrop only
        // receives gestures that begin outside the drawer's bounds.
        drawerView.addGestureRecognizer(closeSwipe)
        updateDrawerSelection()
    }

    func makeDrawerBarButtonItem() -> UIBarButtonItem {
        UIBarButtonItem(
            image: UIImage(systemName: "line.3.horizontal"),
            style: .plain,
            target: self,
            action: #selector(openDrawer)
        )
    }

    @objc private func openDrawer() {
        guard !isDrawerOpen else { return }
        isDrawerOpen = true
        drawerBackdrop.isHidden = false
        drawerLeadingConstraint?.constant = 0
        UIView.animate(
            withDuration: 0.25,
            delay: 0,
            options: [.curveEaseOut, .beginFromCurrentState]
        ) {
            self.drawerBackdrop.alpha = 1
            self.view.layoutIfNeeded()
        }
    }

    @objc private func closeDrawer() {
        guard isDrawerOpen else { return }
        isDrawerOpen = false
        drawerLeadingConstraint?.constant = -(drawerView.bounds.width + 16)
        UIView.animate(
            withDuration: 0.2,
            delay: 0,
            options: [.curveEaseIn, .beginFromCurrentState]
        ) {
            self.drawerBackdrop.alpha = 0
            self.view.layoutIfNeeded()
        } completion: { _ in
            self.drawerBackdrop.isHidden = true
        }
    }

    @objc private func selectDrawerDestination(_ sender: UIButton) {
        activateDrawerDestination(at: sender.tag)
        closeDrawer()
    }

    private func activateDrawerDestination(at index: Int) {
        guard drawerControllers.indices.contains(index) else { return }
        if index == 1 {
            drawerControllers[index] = makeMangaUpdatesViewController()
            drawerControllers[index].children.first?.navigationItem.leftBarButtonItem = nil
        }
        let controller = drawerControllers[index]
        if let tab = viewControllers?.firstIndex(of: controller) {
            selectedIndex = tab
        } else if presentedViewController == nil {
            present(controller, animated: true)
        }
    }

    private func makeMangaUpdatesViewController() -> NavigationController {
        let path = NavigationCoordinator(rootViewController: nil)
        let hostingController = UIHostingController(
            rootView: MangaUpdatesView()
                .environmentObject(path)
                .appTheme()
        )
        path.rootViewController = hostingController

        let navigationController = NavigationController(
            rootViewController: hostingController
        )
        navigationController.navigationBar.prefersLargeTitles = true
        navigationController.tabBarItem = UITabBarItem(
            title: drawerDestinations[1].title,
            image: UIImage(systemName: drawerDestinations[1].symbol),
            tag: 1
        )
        hostingController.navigationItem.leftBarButtonItem =
            makeDrawerBarButtonItem()
        return navigationController
    }

    @objc private func handleEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        if gesture.state == .recognized {
            openDrawer()
        }
    }

    @objc private func handleDrawerCloseSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard gesture.state == .recognized else { return }
        closeDrawer()
    }

    private func updateDrawerSelection() {
        for (index, button) in drawerButtons.enumerated() {
            guard var configuration = button.configuration else { continue }
            let isSelected = index == selectedDrawerIndex
            configuration.baseForegroundColor = isSelected
                ? AppAccentColor.uiColor
                : .label
            var background = configuration.background
            background.backgroundColor = isSelected
                ? AppAccentColor.uiColor.withAlphaComponent(0.12)
                : .clear
            configuration.background = background
            button.configuration = configuration
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    func updateFrame(animated: Bool = false) {
        if originalFrame == .zero {
            let bannerHeight = (UIApplication.shared.connectedScenes.first?.delegate as? SceneDelegate)?.totalBannerHeight ?? 0
            originalFrame = view.frame
            shrunkFrame = .init(
                x: originalFrame.origin.x,
                y: originalFrame.origin.y + bannerHeight,
                width: originalFrame.width,
                height: originalFrame.height - bannerHeight
            )
        }
        func commit() {
            if UserDefaults.standard.bool(forKey: "General.incognitoMode") {
                view.frame = shrunkFrame
            } else {
                view.frame = originalFrame
            }
        }
        if animated {
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                commit()
            }
        } else {
            commit()
        }
    }
}

extension TabBarController {
    func showLibraryRefreshView() {
        libraryRefreshDetailLabel.text = NotificationManager.calculatingLibraryRefreshDetail
        libraryProgressView.setProgress(value: 0, withAnimation: false)
        libraryRefreshAccessory.layer.opacity = 0
        view.addSubview(libraryRefreshAccessory)
        UIView.animate(withDuration: 0.5) {
            self.libraryRefreshAccessory.layer.opacity = 1
        }
    }

    func setLibraryRefreshProgress(_ progress: LibraryRefreshProgress) {
        libraryRefreshDetailLabel.text = progress.localizedDetail
        libraryProgressView.setProgress(value: progress.fractionCompleted, withAnimation: true)
    }

    func hideAccessoryView() {
        UIView.animate(withDuration: 0.5) {
            self.libraryRefreshAccessory.layer.opacity = 0
        } completion: { _ in
            self.libraryRefreshAccessory.removeFromSuperview()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height: CGFloat = 48
        let padding: CGFloat = 16
        libraryRefreshAccessory.frame = CGRect(
            x: view.safeAreaInsets.left + padding,
            y: view.bounds.height - view.safeAreaInsets.bottom - tabBar.frame.height - height - padding,
            width: view.bounds.width - padding * 2 - view.safeAreaInsets.left - view.safeAreaInsets.right,
            height: height
        )
        updateFrame()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        originalFrame = .init(origin: self.originalFrame.origin, size: size)
        shrunkFrame = self.originalFrame
        coordinator.animate { _ in
            self.view.setNeedsLayout()
        } completion: { _ in
            let bannerHeight = (UIApplication.shared.connectedScenes.first?.delegate as? SceneDelegate)?.totalBannerHeight ?? 0
            self.shrunkFrame = .init(
                x: self.originalFrame.origin.x,
                y: self.originalFrame.origin.y + bannerHeight,
                width: self.originalFrame.width,
                height: self.originalFrame.height - bannerHeight
            )
            self.updateFrame(animated: true)
        }
    }
}

extension TabBarController {
    private func checkForSettingsPop() {
        let settingsIndex = 6
        if
            selectedDrawerIndex == previousSelectedIndex,
            previousSelectedIndex == settingsIndex
        {
            settingsPath?.navigationController?.popToRootViewController(animated: true)
        }
        previousSelectedIndex = selectedDrawerIndex
    }
}

// MARK: - Keyboard Shortcuts
extension TabBarController {
    override var keyCommands: [UIKeyCommand]? {
        drawerDestinations.enumerated().map { index, destination in
            UIKeyCommand(
                title: destination.title,
                action: #selector(selectTab),
                input: "\(index + 1)",
                modifierFlags: .shiftOrCommand,
                alternates: [],
                attributes: [],
                state: .off
            )
        }
    }

    @objc private func selectTab(sender: UIKeyCommand) {
        guard
            let input = sender.input,
            let newIndex = Int(input),
            newIndex >= 1 && newIndex <= drawerControllers.count
        else { return }
        activateDrawerDestination(at: newIndex - 1)
    }

    override var canBecomeFirstResponder: Bool { true }
}

private struct RecomMoreView: View {
    let onSelectDestination: (Int) -> Void
    let onOpenCloudLibrary: () -> Void

    @AppStorage("General.incognitoMode") private var incognitoMode = false
    @AppStorage("General.useSystemAppearance") private var useSystemAppearance = true
    @State private var showProfile = false
    @State private var syncing = false
    @State private var lastSync = RecomAccount.lastSyncText
    @State private var syncStatus: String?

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                profileHeroCard
                quickToggles
                sectionCard(
                    title: "READING & ACTIVITY",
                    rows: [
                        MoreRow(title: NSLocalizedString("RECENT_UPDATES", value: "Recent Updates", comment: ""),
                                icon: "bell.fill", color: .orange) { onSelectDestination(1) },
                        MoreRow(title: NSLocalizedString("READING_HISTORY", value: "Reading History", comment: ""),
                                icon: "clock.fill", color: .teal) { onSelectDestination(2) }
                    ]
                )
                sectionCard(
                    title: "LIBRARY & DATA",
                    rows: [
                        MoreRow(title: NSLocalizedString("EXTENSIONS", value: "Extensions", comment: ""),
                                icon: "shippingbox.fill", color: .purple) { onSelectDestination(4) },
                        MoreRow(title: NSLocalizedString("DOWNLOAD_QUEUE"),
                                icon: "arrow.down.circle.fill", color: .blue) { onSelectDestination(5) },
                        MoreRow(title: "Cloud library",
                                icon: "icloud.fill", color: gold) { onOpenCloudLibrary() }
                    ]
                )
                sectionCard(
                    title: "APP",
                    rows: [
                        MoreRow(title: NSLocalizedString("SETTINGS"),
                                icon: "gearshape.fill", color: .gray) { onSelectDestination(6) }
                    ]
                )
            }
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("More")
        .sheet(isPresented: $showProfile, onDismiss: {
            lastSync = RecomAccount.lastSyncText
        }) {
            RecomAccountView()
        }
        .onAppear {
            lastSync = RecomAccount.lastSyncText
        }
    }

    private var profileHeroCard: some View {
        Button { showProfile = true } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(gold.opacity(0.18))
                            .frame(width: 48, height: 48)
                        Image(systemName: RecomAccount.signedIn ? "icloud.fill" : "person.crop.circle")
                            .font(.title2)
                            .foregroundColor(gold)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(RecomAccount.signedIn ? "Recom account" : "Sign in to Recom")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Text(syncStatus ?? (lastSync.map { "Last synced \($0)" } ?? "Cloud sync for library & updates"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if RecomAccount.signedIn {
                        Button {
                            runQuickSync()
                        } label: {
                            HStack(spacing: 5) {
                                if syncing {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.caption.weight(.bold))
                                }
                                Text(syncing ? "Syncing" : "Sync")
                                    .font(.caption.weight(.bold))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(gold)
                            .foregroundColor(.black)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(syncing)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    private var quickToggles: some View {
        HStack(spacing: 12) {
            toggleCard(
                title: "Incognito",
                subtitle: incognitoMode ? "History paused" : "Tracking on",
                icon: "eyeglasses",
                color: .indigo,
                isOn: incognitoMode
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                incognitoMode.toggle()
                NotificationCenter.default.post(name: .incognitoMode, object: nil)
            }
            toggleCard(
                title: "System theme",
                subtitle: useSystemAppearance ? "Auto light/dark" : "Manual",
                icon: "circle.lefthalf.filled",
                color: .blue,
                isOn: useSystemAppearance
            ) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                useSystemAppearance.toggle()
                if useSystemAppearance {
                    UIApplication.shared.firstKeyWindow?.overrideUserInterfaceStyle = .unspecified
                } else {
                    let isLight = UserDefaults.standard.integer(forKey: "General.appearance") == 0
                    UIApplication.shared.firstKeyWindow?.overrideUserInterfaceStyle = isLight ? .light : .dark
                }
            }
        }
    }

    private func toggleCard(
        title: String,
        subtitle: String,
        icon: String,
        color: Color,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(isOn ? .white : color)
                        .frame(width: 30, height: 30)
                        .background(isOn ? color : color.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    Spacer()
                    Circle()
                        .fill(isOn ? color : Color.secondary.opacity(0.25))
                        .frame(width: 10, height: 10)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? color.opacity(0.12) : Color(.secondarySystemGroupedBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(isOn ? color.opacity(0.4) : Color.clear, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private struct MoreRow: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        let color: Color
        let action: () -> Void
    }

    private func sectionCard(title: String, rows: [MoreRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.leading, 6)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Button(action: row.action) {
                        HStack(spacing: 12) {
                            Image(systemName: row.icon)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(row.color)
                                .frame(width: 32, height: 32)
                                .background(row.color.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            Text(row.title)
                                .font(.body)
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < rows.count - 1 {
                        Divider().padding(.leading, 58)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private func runQuickSync() {
        guard !syncing else { return }
        syncing = true
        syncStatus = "Syncing…"
        Task { @MainActor in
            let count = await RecomAccount.forceSyncAll()
            lastSync = RecomAccount.lastSyncText
            syncStatus = count.map { "Synced \($0) titles" } ?? "Sync failed"
            syncing = false
        }
    }
}
