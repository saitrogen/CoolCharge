#!/usr/bin/env swift
// Creates the Ed25519 key that signs CoolCharge updates, in the private key file format
// that Sparkle's `sign_update --ed-key-file` reads: the base64 of the 32-byte seed.
// Only the public key is ever printed.
//
//   swift Scripts/generate-update-key.swift                create the key (never overwrites)
//   swift Scripts/generate-update-key.swift --public-key   print the public key of the existing key
//
// The key file is ~/.config/coolcharge/sparkle_ed25519.key, or $COOLCHARGE_SIGNING_KEY.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

let override = ProcessInfo.processInfo.environment["COOLCHARGE_SIGNING_KEY"] ?? ""
let keyURL = override.isEmpty
    ? FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/coolcharge/sparkle_ed25519.key")
    : URL(fileURLWithPath: override)

switch Array(CommandLine.arguments.dropFirst()) {
case ["--public-key"]:
    guard let text = try? String(contentsOf: keyURL, encoding: .utf8),
          let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed)
    else { fail("no readable signing key at \(keyURL.path)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())

case []:
    let directory = keyURL.deletingLastPathComponent()
    do {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    } catch {
        fail("cannot create \(directory.path): \(error.localizedDescription)")
    }
    // Tighten only the dedicated default folder; a custom path may sit in a shared one.
    if override.isEmpty, chmod(directory.path, 0o700) != 0 {
        fail("cannot set permissions on \(directory.path)")
    }

    let key = Curve25519.Signing.PrivateKey()
    // O_EXCL makes "never overwrite" atomic, and the file is 0600 from the start.
    let descriptor = open(keyURL.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    if descriptor < 0 {
        if errno == EEXIST { fail("\(keyURL.path) already exists; refusing to overwrite it") }
        fail("cannot create \(keyURL.path): \(String(cString: strerror(errno)))")
    }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
        guard fchmod(descriptor, 0o600) == 0 else { fail("cannot set permissions on the key file") }
        try file.write(contentsOf: Data(key.rawRepresentation.base64EncodedString().utf8))
        try file.close()
    } catch {
        fail("cannot write the key file: \(error.localizedDescription)")
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())

default:
    fail("usage: generate-update-key.swift [--public-key]")
}
