#!/usr/bin/env swift
import CryptoKit
import Foundation

// Offline only. Supply the 32 raw Ed25519 private key bytes on stdin, never as an argument.
guard CommandLine.arguments.count == 3, CommandLine.arguments[1].wholeMatch(of: #/[a-zA-Z0-9_-]{1,64}/#) != nil else {
    fatalError("Usage: swift scripts/sign-media-catalog.swift KEY_ID CATALOG_DIRECTORY < offline-key")
}
let directory = URL(filePath: CommandLine.arguments[2])
let payload = try Data(contentsOf: directory.appending(path: "catalog.json"))
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: FileHandle.standardInput.readDataToEndOfFile())
let signature = try key.signature(for: payload)
guard key.publicKey.isValidSignature(signature, for: payload) else { fatalError("Signing failed") }
let envelope = ["keyID": CommandLine.arguments[1], "signature": signature.base64EncodedString(),
                "sha256": SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()]
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
try encoder.encode(envelope).write(to: directory.appending(path: "catalog.sig"), options: .atomic)
print("Public key for the app trust store", key.publicKey.rawRepresentation.base64EncodedString())
