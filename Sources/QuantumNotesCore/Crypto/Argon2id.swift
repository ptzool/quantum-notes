import CArgon2
import Foundation

/// Argon2id (RFC 9106, version 0x13) through the vendored reference implementation.
enum Argon2id {
    struct Parameters: Equatable {
        var iterations: Int
        var memoryKiB: Int
        var parallelism: Int
    }

    /// Derives `length` bytes. `secret` and `associatedData` are the optional RFC 9106 inputs
    /// (used by the test vectors). The library wipes its working memory before returning.
    static func derive(
        password: [UInt8], salt: [UInt8], parameters: Parameters, length: Int = 64,
        secret: [UInt8] = [], associatedData: [UInt8] = []
    ) throws -> Data {
        guard let iterations = UInt32(exactly: parameters.iterations),
              let memory = UInt32(exactly: parameters.memoryKiB),
              let lanes = UInt32(exactly: parameters.parallelism),
              let outputLength = UInt32(exactly: length) else { throw VaultError.corruptedData("KDF paraméterek") }
        var output = [UInt8](repeating: 0, count: length)
        var passwordCopy = password, saltCopy = salt, secretCopy = secret, adCopy = associatedData
        defer {
            output.wipe()
            passwordCopy.wipe()
            secretCopy.wipe()
        }
        let status: Int32 = output.withUnsafeMutableBufferPointer { out in
            passwordCopy.withUnsafeMutableBufferPointer { pwd in
                saltCopy.withUnsafeMutableBufferPointer { saltBuffer in
                    secretCopy.withUnsafeMutableBufferPointer { secretBuffer in
                        adCopy.withUnsafeMutableBufferPointer { adBuffer in
                            var context = argon2_context(
                                out: out.baseAddress, outlen: outputLength,
                                pwd: pwd.baseAddress, pwdlen: UInt32(pwd.count),
                                salt: saltBuffer.baseAddress, saltlen: UInt32(saltBuffer.count),
                                secret: secretBuffer.baseAddress, secretlen: UInt32(secretBuffer.count),
                                ad: adBuffer.baseAddress, adlen: UInt32(adBuffer.count),
                                t_cost: iterations, m_cost: memory, lanes: lanes, threads: lanes,
                                version: UInt32(ARGON2_VERSION_13.rawValue),
                                allocate_cbk: nil, free_cbk: nil, flags: 0 // ARGON2_DEFAULT_FLAGS; internal memory is wiped (FLAG_clear_internal_memory)
                            )
                            return argon2_ctx(&context, Argon2_id)
                        }
                    }
                }
            }
        }
        guard status == ARGON2_OK.rawValue else { throw VaultError.corruptedData("Argon2id") }
        return Data(output)
    }
}
