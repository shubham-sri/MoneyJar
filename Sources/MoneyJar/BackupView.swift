import AppKit
import MoneyJarCore
import MoneyJarUI
import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("backupFolder") private var savedFolder = ""
    @ViewState private var drives: [URL] = []
    @ViewState private var backups: [URL] = []
    @ViewState private var settingPassphrase = false
    @ViewState private var restoring: RestoreFile?
    @ViewState private var status: String?
    @ViewState private var confirmUndo = false

    struct RestoreFile: Identifiable { let id = UUID(); let file: BackupFile }

    private var folder: URL? {
        // A folder that has gone away (say, Google Drive was removed) must not be quietly recreated.
        if !savedFolder.isEmpty, FileManager.default.fileExists(atPath: savedFolder) { return URL(fileURLWithPath: savedFolder) }
        return drives.count == 1 ? drives[0].appendingPathComponent("MoneyJar Backups") : nil
    }
    private var folderIsDrive: Bool { folder?.path.contains("/CloudStorage/GoogleDrive-") ?? false }

    var body: some View {
        Page(title: "Backup", scrolls: false, hasAmounts: false) {} content: {
        Form {
            if store.contents.backupKeys == nil {
                Section("Protect your backups") {
                    Text("Backups are encrypted before they leave this Mac. Choose a passphrase to lock them. You'll need it to restore, and nobody can reset it for you.")
                    Button("Choose a passphrase") { settingPassphrase = true }.buttonStyle(.primary)
                }
            } else {
                Section {
                    if let folder {
                        LabeledContent(folderIsDrive ? "Google Drive folder" : "Backup folder") {
                            Text(folder.lastPathComponent).help(folder.path)
                        }
                        HStack {
                            Button("Back up now") { backUp(to: folder) }.buttonStyle(.primary)
                            Button("Change folder…", action: chooseFolder).buttonStyle(.secondary)
                            Button("Show in Finder") { NSWorkspace.shared.open(folder) }.buttonStyle(.secondary)
                                .disabled(!FileManager.default.fileExists(atPath: folder.path))
                        }
                    } else {
                        Text(drives.count > 1
                             ? "You have more than one Google Drive account on this Mac. Choose the folder to use."
                             : "Google Drive for Desktop isn't set up on this Mac. Install it (free) for one-click backups, or save a backup file and upload it in your browser.")
                        HStack {
                            Button("Save and open Google Drive…", action: saveForBrowser).buttonStyle(.primary)
                            Button("Choose folder…", action: chooseFolder).buttonStyle(.secondary)
                            if drives.isEmpty { Link("Get Google Drive for Desktop", destination: URL(string: "https://www.google.com/drive/download/")!) }
                        }
                    }
                } header: { Text("Back up") } footer: {
                    Footnote(status ?? store.contents.lastBackup.map { "Last backup: \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No backup yet.")
                }
                Section {
                    LabeledContent("Backup passphrase") { Button("Change…") { settingPassphrase = true } }
                    LabeledContent("Recovery key file") { Button("Save…", action: saveRecoveryKey) }
                } header: { Text("Keys") } footer: {
                    Footnote("The recovery key file opens your backups if you forget the passphrase. Keep it somewhere other than Google Drive.")
                }
            }
            Section {
                ForEach(backups.prefix(8), id: \.self) { url in
                    LabeledContent(url.deletingPathExtension().lastPathComponent) { Button("Restore…") { load(url) } }
                }
                Button("Choose a backup file…", action: chooseBackup)
                if store.canUndoRestore { Button("Undo last restore…") { confirmUndo = true } }
            } header: { Text("Restore") } footer: {
                if backups.isEmpty {
                    Footnote("If your backup is on Google Drive in the browser, download it first, then choose it here.")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        }
        .onAppear(perform: refresh)
        .sheet(isPresented: $settingPassphrase) { PassphraseSheet(changing: store.contents.backupKeys != nil) }
        .sheet(item: $restoring, onDismiss: refresh) { RestoreSheet(file: $0.file) }
        .confirmationDialog("Go back to your data from before the restore?", isPresented: $confirmUndo) {
            Button("Undo restore", role: .destructive) { store.undoRestore() }
        } message: { Text("Anything added since the restore will be lost.") }
    }

    private func refresh() {
        drives = DriveFolder.detect()
        backups = folder.map(DriveFolder.backups(in:)) ?? []
    }

    private var savedMessage: String {
        let d = store.data
        return "Backup saved and checked (jars: \(d.jars.count), EMIs: \(d.loans.count), transactions: \(d.transactionCount))."
    }

    private func backUp(to folder: URL) {
        guard store.writeBackup(to: folder.appendingPathComponent(DriveFolder.fileName())) else { return }
        status = savedMessage + (folderIsDrive ? " Google Drive uploads it in the background." : "")
        refresh()
    }

    private func saveForBrowser() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = DriveFolder.fileName()
        guard panel.runModal() == .OK, let url = panel.url, store.writeBackup(to: url) else { return }
        status = "\(savedMessage) Drag \(url.lastPathComponent) into Google Drive to upload it."
        NSWorkspace.shared.activateFileViewerSelecting([url])
        NSWorkspace.shared.open(URL(string: "https://drive.google.com/drive/my-drive")!)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use folder"
        panel.directoryURL = drives.first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        savedFolder = url.path
        refresh()
    }

    private func chooseBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: BackupFile.fileExtension) ?? .data]
        panel.directoryURL = folder
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    private func load(_ url: URL) {
        do { restoring = .init(file: try BackupFile.read(Data(contentsOf: url))) } catch { store.alert = error.localizedDescription }
    }

    private func saveRecoveryKey() {
        guard let keys = store.contents.backupKeys else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MoneyJar recovery key.txt"
        panel.message = "Anyone with this file can open your backups. Don't keep it in Google Drive."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try keys.recoveryKeyFile.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { store.alert = "The recovery key wasn't saved. \(error.localizedDescription)" }
    }
}

struct PassphraseSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let changing: Bool
    @ViewState private var passphrase = ""
    @ViewState private var again = ""
    @ViewState private var busy = false

    private var ready: Bool { passphrase.count >= 12 && passphrase == again && !busy }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SecureField("Passphrase", text: $passphrase, prompt: Text("Required"))
                    SecureField("Type it again", text: $again, prompt: Text("Required"))
                } header: { Text(changing ? "Change backup passphrase" : "Backup passphrase") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Footnote("Use at least 12 characters. Four or five random words work well.")
                        if changing { Footnote("Backups you've already made keep their old passphrase.") }
                        if !again.isEmpty && again != passphrase { Footnote("The two passphrases don't match.", isError: true) }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            SheetButtons(confirm: "Save passphrase", disabled: !ready, cancel: { dismiss() }) {
                guard ready else { return }
                busy = true
                Task { await store.setBackupPassphrase(passphrase); dismiss() }
            }
        }
        .frame(width: 440, height: 270)
    }
}

struct RestoreSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let file: BackupFile
    @ViewState private var passphrase = ""
    @ViewState private var message: String?
    @ViewState private var busy = false
    @ViewState private var opened: (data: AppData, keys: BackupKeys)?

    init(file: BackupFile, opened: (data: AppData, keys: BackupKeys)? = nil) {
        self.file = file
        _opened = ViewState(initialValue: opened)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let opened {
                    Section {
                        LabeledContent("Jars", value: "\(opened.data.jars.count)")
                        LabeledContent("Saved in jars") { AmountText(Money.format(opened.data.jars.reduce(0) { $0 + opened.data.saved(in: $1.id) })) }
                        LabeledContent("EMIs", value: "\(opened.data.loans.count)")
                        LabeledContent("Recurring payments", value: "\(opened.data.recurring.count)")
                        LabeledContent("Transactions", value: "\(opened.data.transactionCount)")
                    } header: { Text("Backup from \(file.createdAt.formatted(date: .abbreviated, time: .shortened))") } footer: {
                        Footnote("Restoring replaces everything in MoneyJar on this Mac. You can undo it from the Backup screen.")
                    }
                } else {
                    Section {
                        SecureField("Backup passphrase", text: $passphrase, prompt: Text("Required"))
                        LabeledContent("Forgot it?") { Button("Use recovery key file…", action: useKeyFile) }
                    } header: { Text("Unlock backup from \(file.createdAt.formatted(date: .abbreviated, time: .shortened))") } footer: {
                        Footnote(message ?? " ", isError: true)
                    }
                }
            }
            .formStyle(.grouped)
            if let opened {
                SheetButtons(confirm: "Replace my data", cancel: { dismiss() }) {
                    if store.restore(opened.data, keys: opened.keys) { dismiss() }
                }
            } else {
                SheetButtons(confirm: "Unlock backup", disabled: passphrase.isEmpty || busy, cancel: { dismiss() }) { open(.passphrase(passphrase)) }
            }
        }
        .frame(width: 460, height: opened == nil ? 240 : 310)
    }

    private func open(_ secret: BackupFile.Secret) {
        busy = true
        Task {
            do {
                opened = try await Task.detached { [file] in try file.open(with: secret) }.value
            } catch { message = error.localizedDescription }
            busy = false
        }
    }

    private func useKeyFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { open(.recoveryKeyFile(try Data(contentsOf: url))) } catch { message = error.localizedDescription }
    }
}
