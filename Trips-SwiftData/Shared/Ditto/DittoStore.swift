//
//  File.swift
//  SampleTrips
//
//  Created by Erik Everson on 6/11/24.
//  Copyright © 2024 Apple. All rights reserved.
//

import SwiftData
import Foundation
import DittoSwift
import DictionaryCoder

final class DittoStoreConfiguration: DataStoreConfiguration {
    typealias Store = DittoStore

    var name: String
    var schema: Schema?
    var fileURL: URL

    init(name: String, schema: Schema? = nil, fileURL: URL) {
        self.name = name
        self.schema = schema
        self.fileURL = fileURL
    }

    static func == (lhs: DittoStoreConfiguration, rhs: DittoStoreConfiguration) -> Bool {
        return lhs.name == rhs.name
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
    }
}

final class DittoStore: DataStore {
    typealias Configuration = DittoStoreConfiguration
    typealias Snapshot = DefaultSnapshot

    var configuration: DittoStoreConfiguration
    var name: String
    var schema: Schema
    var identifier: String

    init(_ configuration: DittoStoreConfiguration, migrationPlan: (any SchemaMigrationPlan.Type)?) throws {
        self.configuration = configuration
        self.name = configuration.name
        self.schema = configuration.schema!
        self.identifier = configuration.fileURL.lastPathComponent
    }

    func save(_ request: DataStoreSaveChangesRequest<Snapshot>) throws -> DataStoreSaveChangesResult<Snapshot> {
        var remappedIdentifiers = [PersistentIdentifier: PersistentIdentifier]()
        var serializedTrips = try self.read()

        for snapshot in request.inserted {
            let permanentIdentifier = try PersistentIdentifier.identifier(for: identifier,
                                                                          entityName: snapshot.persistentIdentifier.entityName,
                                                                          primaryKey: UUID())
            let permanentSnapshot = snapshot.copy(persistentIdentifier: permanentIdentifier)
            serializedTrips[permanentIdentifier] = permanentSnapshot
            remappedIdentifiers[snapshot.persistentIdentifier] = permanentIdentifier
            //try DittoManager.shared.create(snapshot)
        }

        for snapshot in request.updated {
            serializedTrips[snapshot.persistentIdentifier] = snapshot
            //try DittoManager.shared.update(snapshot)
        }

        for snapshot in request.deleted {
            serializedTrips[snapshot.persistentIdentifier] = nil
            //try DittoManager.shared.evict(snapshot)
        }

        // Rewrite stale temporary identifiers in relationship references
        // to their permanent counterparts before persisting to disk.
        if !remappedIdentifiers.isEmpty {
            serializedTrips = try Self.remapRelationshipReferences(in: serializedTrips, using: remappedIdentifiers)
        }

        try self.write(serializedTrips)
        return DataStoreSaveChangesResult<Snapshot>(for: self.identifier,
                                                           remappedIdentifiers: remappedIdentifiers)
    }

    func fetch<T>(_ request: DataStoreFetchRequest<T>) throws -> DataStoreFetchResult<T, Snapshot> where T : PersistentModel {
        if request.descriptor.predicate != nil {
            throw DataStoreError.preferInMemoryFilter
        } else if request.descriptor.sortBy.count > 0 {
            throw DataStoreError.preferInMemorySort
        }

        let objs = try self.read()
        // With the fetch request we would need to support predicates so that someone can get the data that they want with the fetch.
        //let objs = try! DittoManager.shared.read()

        // Filter fetchedSnapshots to only the requested entity type. Without this,
        // SwiftData attempts to materialize unrelated entity types and crashes.
        // See: https://developer.apple.com/forums/thread/769717
        let snapshots = objs.values.filter {
            $0.persistentIdentifier.entityName == String(describing: T.self)
        }
        return DataStoreFetchResult(descriptor: request.descriptor, fetchedSnapshots: snapshots, relatedSnapshots: objs)
    }

    /// Re-encodes snapshots, replacing temporary identifier references with
    /// their permanent counterparts so relationships resolve on the next read.
    private static func remapRelationshipReferences(
        in snapshots: [PersistentIdentifier: Snapshot],
        using remappedIdentifiers: [PersistentIdentifier: PersistentIdentifier]
    ) throws -> [PersistentIdentifier: Snapshot] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // Build find/replace pairs from the identifier remapping
        var replacements = [(String, String)]()
        for (oldId, newId) in remappedIdentifiers {
            let oldJson = String(data: try encoder.encode(oldId), encoding: .utf8)!
            let newJson = String(data: try encoder.encode(newId), encoding: .utf8)!
            replacements.append((oldJson, newJson))
        }

        var result = [PersistentIdentifier: Snapshot]()
        for (id, snapshot) in snapshots {
            var json = String(data: try encoder.encode(snapshot), encoding: .utf8)!
            var changed = false
            for (oldJson, newJson) in replacements {
                if json.contains(oldJson) {
                    json = json.replacingOccurrences(of: oldJson, with: newJson)
                    changed = true
                }
            }
            if changed {
                result[id] = try decoder.decode(Snapshot.self, from: json.data(using: .utf8)!)
            } else {
                result[id] = snapshot
            }
        }
        return result
    }

    func read() throws -> [PersistentIdentifier: Snapshot] {
        if FileManager.default.fileExists(atPath: configuration.fileURL.path(percentEncoded: false)) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            let trips = try decoder.decode([Snapshot].self, from: try Data(contentsOf: configuration.fileURL))
            var result = [PersistentIdentifier: Snapshot]()
            trips.forEach { s in
                result[s.persistentIdentifier] = s
            }
            return result
        } else {
            return [:]
        }
    }

    func write(_ trips: [PersistentIdentifier: Snapshot]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let trips = trips.values.map({ $0 })
        let jsonData = try encoder.encode(trips)
        print("file being stored here: \(configuration.fileURL.absoluteString)")
        try jsonData.write(to: configuration.fileURL)
    }
}

//final class DittoSnapshot: DataStoreSnapshot {
//    let persistentIdentifier: PersistentIdentifier
//
//    init(from: any BackingData, relatedBackingDatas: inout [PersistentIdentifier : any BackingData]) {
//
//    }
//    
//    func copy(persistentIdentifier: PersistentIdentifier) -> Self {
//
//    }
//
//}
