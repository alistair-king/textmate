import AppKit
import SwiftUI
import Combine

private class KeyablePanel: NSPanel {
	override var canBecomeKey: Bool { true }
}

@MainActor @objc public class OakCommandPalette: NSObject, NSWindowDelegate {
	@objc public weak var delegate: OakCommandPaletteDelegate?
	@objc public private(set) weak var parentWindow: NSWindow?

	private let theme: OakThemeEnvironment
	private var panel: KeyablePanel?
	private var viewModel: CommandPaletteViewModel?
	private var cancellables = Set<AnyCancellable>()

	@objc public init(theme: OakThemeEnvironment) {
		self.theme = theme
		super.init()
	}

	// With a parent the palette is attached above it; without one (no windows
	// open) it stands alone in the upper part of the main screen.
	@objc public func show(in requestedParent: NSWindow?, items: [OakCommandPaletteItem]) {
		// Invoked again while the palette is key: keep the original parent.
		let parentWindow = (requestedParent != nil && requestedParent === panel) ? self.parentWindow : requestedParent

		// Tear down existing panel without notifying delegate
		if let p = panel {
			p.parent?.removeChildWindow(p)
			p.orderOut(nil)
			panel = nil
			viewModel = nil
			cancellables.removeAll()
		}

		self.parentWindow = parentWindow

		let vm = CommandPaletteViewModel()
		let defaults = UserDefaults.standard
		vm.loadProjectVisibility(
			workspaces: Set(defaults.stringArray(forKey: "commandPaletteHiddenWorkspaces") ?? []),
			projects: Set(defaults.stringArray(forKey: "commandPaletteHiddenProjects") ?? []),
			projectWorkspaces: defaults.dictionary(forKey: "commandPaletteHiddenProjectWorkspaces") as? [String: [String]] ?? [:])
		vm.onProjectVisibilityChanged = { [weak vm] in
			guard let vm else { return }
			defaults.set(vm.hiddenWorkspaceIdentifiers.sorted(), forKey: "commandPaletteHiddenWorkspaces")
			defaults.set(vm.hiddenProjectIdentifiers.sorted(), forKey: "commandPaletteHiddenProjects")
			defaults.set(vm.hiddenProjectWorkspaces, forKey: "commandPaletteHiddenProjectWorkspaces")
		}

		let commands = items.filter {
			$0.category == .menuAction || $0.category == .bundleCommand
		}
		vm.setItems(commands, forMode: .commands)

		let projects = items.filter { $0.category == .recentProject }
		vm.setItems(projects, forMode: .recentProjects)

		vm.onItemSelected = { [weak self] item in
			guard let self else { return }
			let parent = self.parentWindow
			self.dismissWithoutNotify()
			// Re-focus parent window so responder chain actions work
			parent?.makeKeyAndOrderFront(nil)
			self.delegate?.commandPaletteDidSelectItem(item)
		}
		vm.onDismiss = { [weak self] in
			self?.dismiss()
		}
		vm.onModeSwitch = { [weak self] mode in
			self?.delegate?.commandPaletteRequestItems(forMode: mode.intValue) ?? []
		}
		vm.onSearchDocument = { [weak self] query in
			self?.delegate?.commandPaletteSearchDocument(query) ?? []
		}
		vm.onNewProject = { [weak self] in
			self?.dismissForProjectAction { $0.commandPaletteRequestNewProject() }
		}
		vm.onImportProject = { [weak self] in
			self?.dismissForProjectAction { $0.commandPaletteRequestImportProject() }
		}
		vm.onNewWorktree = { [weak self] item in
			self?.dismissForProjectAction { $0.commandPaletteRequestNewWorktree(item) }
		}

		self.viewModel = vm

		// Standing alone, focus changes don't close the palette, so it closes
		// when a window opens or comes forward (even while it isn't key itself).
		if parentWindow == nil {
			NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
				.sink { [weak self] notification in
					MainActor.assumeIsolated {
						guard let self, let window = notification.object as? NSWindow, window !== self.panel, window.canBecomeMain else { return }
						self.dismiss()
					}
				}
				.store(in: &cancellables)
		}

		let rootView = CommandPaletteView(viewModel: vm)
			.environmentObject(theme)

		let hostingView = NSHostingView(rootView: rootView)

		let parentFrame = parentWindow?.frame ?? (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
		let panelWidth = min(max(parentFrame.width * 0.5, 400), 700)
		let panelHeight: CGFloat = 400

		let panelX = parentFrame.origin.x + (parentFrame.width - panelWidth) / 2
		let panelY = parentFrame.origin.y + parentFrame.height * 0.75 - panelHeight / 2

		let panelFrame = NSRect(x: panelX, y: panelY, width: panelWidth, height: panelHeight)

		let p = KeyablePanel(
			contentRect: panelFrame,
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		p.level = .floating
		// Match an explicitly themed parent, or follow system appearance when
		// its appearance is nil. Set this before attaching the hosting view.
		p.appearance = parentWindow?.appearance
		p.isOpaque = false
		p.backgroundColor = .clear
		p.hasShadow = true
		p.isMovableByWindowBackground = true
		p.contentView = hostingView
		p.delegate = self

		parentWindow?.addChildWindow(p, ordered: .above)
		p.makeKeyAndOrderFront(nil)

		self.panel = p
	}

	@objc public func loadFrecencyData(_ data: NSDictionary) {
		var entries: [String: FrecencyEntry] = [:]
		for case let (key as String, value as NSDictionary) in data {
			let count = (value["count"] as? Int) ?? 0
			let lastUsed = (value["lastUsed"] as? TimeInterval) ?? 0
			entries[key] = FrecencyEntry(count: count, lastUsed: lastUsed)
		}
		viewModel?.loadFrecency(entries)
	}

	@objc public func updateProjects(_ items: [OakCommandPaletteItem]) {
		viewModel?.updateProjects(items)
	}

	private func dismissWithoutNotify() {
		guard let p = panel else { return }
		p.parent?.removeChildWindow(p)
		p.orderOut(nil)
		panel = nil
		viewModel = nil
		cancellables.removeAll()
	}

	// The actions open dialogs, so the panel goes away first and the request is
	// sent once the menu that triggered it has finished tracking.
	private func dismissForProjectAction(_ action: @escaping (OakCommandPaletteDelegate) -> Void) {
		let parent = parentWindow
		dismiss()
		parent?.makeKeyAndOrderFront(nil)
		DispatchQueue.main.async { [weak self] in
			if let delegate = self?.delegate { action(delegate) }
		}
	}

	@objc public func dismiss() {
		guard panel != nil else { return }
		dismissWithoutNotify()
		delegate?.commandPaletteDidDismiss()
	}

	@objc public var isVisible: Bool {
		panel?.isVisible ?? false
	}

	// MARK: - NSWindowDelegate

	// Attached to a window, the palette closes when it loses focus. Standing
	// alone (no windows open) it stays until Escape, a choice, or a window
	// becoming key (observed in show).
	nonisolated public func windowDidResignKey(_ notification: Notification) {
		Task { @MainActor in
			if self.parentWindow != nil { self.dismiss() }
		}
	}
}
