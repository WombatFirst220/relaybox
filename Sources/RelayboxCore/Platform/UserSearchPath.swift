import Foundation
#if os(Windows)
import WinSDK
#endif

/// `rb install` under Windows: the folder of the running `rb.exe` goes into the search path (`Path`) of the user account
/// – in the registry under `HKEY_CURRENT_USER\Environment`, then `WM_SETTINGCHANGE`, so new terminals see it. The
/// decisions and sentences are pure functions (testable on every system); the registry calls are the only Windows part.
/// [Windows unbelegt – nicht auf Windows gebaut; Abnahme RF-44 (Installationsskript) und RF-47]
public enum UserSearchPath {
    /// What `rb install` does with the search path.
    public enum Step: Equatable, Sendable {
        /// The folder is already in it (in the user's `Path` or in the search path of this process) – nothing to write.
        case already
        /// Write this new value of the user's `Path`.
        case write(String)
    }

    /// The step for `folder`, given the user's `Path` as stored (`userValue`) and the search path of this process
    /// (`processPath`; it also holds the `Path` of the whole machine). Entries are compared with `PathCheck.contains`
    /// (Windows style: case, `/` and `\` and a separator at the end don't matter). A new entry comes last, separated by
    /// `;` (a `;` already at the end is reused).
    public static func step(folder: String, userValue: String, processPath: String) -> Step {
        if PathCheck.contains(dir: folder, in: userValue, style: .windows)
            || PathCheck.contains(dir: folder, in: processPath, style: .windows) {
            return .already
        }
        let base = userValue.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { return .write(folder) }
        return .write(base.hasSuffix(";") ? base + folder : base + ";" + folder)
    }

    /// The folder of the program at `executable` in Windows form (`C:\Users\a\AppData\Local\Programs\Relaybox`) –
    /// also when Foundation wrote it with `/` and a `/` before the drive.
    public static func programFolder(ofExecutable executable: String) -> String {
        let native = PathRules.windowsNativePath(executable)
        guard let cut = native.lastIndex(of: "\\") else { return native }
        let folder = String(native[..<cut])
        // `C:` alone would mean „the current folder of drive C“
        return folder.count == 2 && folder.hasSuffix(":") ? folder + "\\" : folder
    }

    /// Said after the folder went into the search path.
    public static func addedMessage(folder: String) -> String {
        "Befehl `rb` eingerichtet: \(folder) steht jetzt im Suchpfad (PATH). Bitte ein neues Terminal öffnen."
    }

    /// Said when the folder was there already.
    public static func alreadyMessage(folder: String) -> String {
        "Befehl `rb` ist schon eingerichtet: \(folder)"
    }

    /// Said when the search path couldn't be changed.
    public static func failedMessage(folder: String, reason: String) -> String {
        "Der Suchpfad (PATH) ließ sich nicht ändern (\(reason)). Bitte \(folder) von Hand unter "
            + "„Umgebungsvariablen für dieses Konto bearbeiten“ eintragen."
    }

    /// What `install` did.
    public enum Outcome: Equatable, Sendable {
        case added
        case already
        case failed(reason: String)
    }

    #if os(Windows)
    /// Puts `folder` into the user's `Path` (registry `HKEY_CURRENT_USER\Environment`, the value type – `REG_EXPAND_SZ`
    /// or `REG_SZ` – stays as it was) and tells running programs (`WM_SETTINGCHANGE` with „Environment“, at most 5 s).
    /// `processPath`: the search path of this process.
    public static func install(folder: String, processPath: String) -> Outcome {
        var key: HKEY?
        let opened = "Environment".withCString(encodedAs: UTF16.self) { name in
            RegOpenKeyExW(currentUserKey, name, 0, REGSAM(queryValue | setValue), &key)
        }
        guard opened == 0, let key else { return .failed(reason: "Fehler \(opened) beim Öffnen der Registrierung") }
        defer { RegCloseKey(key) }

        var type: DWORD = 0
        var size: DWORD = 0
        let asked = "Path".withCString(encodedAs: UTF16.self) { name in
            RegQueryValueExW(key, name, nil, &type, nil, &size)
        }
        var current = ""
        if asked == 0 {
            var buffer = [UInt16](repeating: 0, count: Int(size) / 2 + 1)
            let read = "Path".withCString(encodedAs: UTF16.self) { name in
                buffer.withUnsafeMutableBytes { raw in
                    RegQueryValueExW(key, name, nil, &type, raw.baseAddress?.assumingMemoryBound(to: BYTE.self), &size)
                }
            }
            guard read == 0 else { return .failed(reason: "Fehler \(read) beim Lesen von Path") }
            current = String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        } else if asked == fileNotFound {
            type = expandString  // no own Path yet: like Windows writes it
        } else {
            return .failed(reason: "Fehler \(asked) beim Lesen von Path")
        }
        guard type == plainString || type == expandString else {
            return .failed(reason: "Path ist kein Text in der Registrierung")
        }

        switch step(folder: folder, userValue: current, processPath: processPath) {
        case .already:
            return .already
        case .write(let value):
            var units = Array(value.utf16) + [0]
            let written = "Path".withCString(encodedAs: UTF16.self) { name in
                units.withUnsafeMutableBytes { raw in
                    RegSetValueExW(key, name, 0, type, raw.baseAddress?.assumingMemoryBound(to: BYTE.self), DWORD(raw.count))
                }
            }
            guard written == 0 else { return .failed(reason: "Fehler \(written) beim Schreiben von Path") }
            announceChange()
            return .added
        }
    }

    /// `WM_SETTINGCHANGE` with „Environment“ to all windows (Explorer reads the new search path; new terminals get it).
    private static func announceChange() {
        "Environment".withCString(encodedAs: UTF16.self) { name in
            var result: DWORD_PTR = 0
            _ = SendMessageTimeoutW(broadcast, UINT(settingChange), 0, LPARAM(Int(bitPattern: name)),
                                    UINT(abortIfHung), 5000, &result)
        }
    }

    // Written out instead of the SDK macros, which aren't all imported into Swift (casts in `HKEY_CURRENT_USER`,
    // `HWND_BROADCAST`).
    private static var currentUserKey: HKEY? { HKEY(bitPattern: Int(Int32(bitPattern: 0x8000_0001))) }
    private static var broadcast: HWND? { HWND(bitPattern: 0xFFFF) }
    private static let queryValue: UInt32 = 0x0001
    private static let setValue: UInt32 = 0x0002
    private static let plainString: DWORD = 1
    private static let expandString: DWORD = 2
    private static let fileNotFound: LSTATUS = 2
    private static let settingChange: UInt32 = 0x001A
    private static let abortIfHung: UInt32 = 0x0002
    #endif
}
