//
//  FissionModel+MLXFiles.swift
//  StemFissionMLX
//
//  Created by David Sherlock on 2026.
//

import StemFission

extension FissionModel {

    /// The folder its safetensors come in.
    public var mlxFolderName: String { "stems-fission-\(rawValue)" }

    /// The files that folder holds.
    public var mlxFileNames: [String] { (["encoder"] + networks.map(\.file)).map { $0 + ".safetensors" } }
}
