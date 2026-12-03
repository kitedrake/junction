import Foundation

// The target: what the user wants an output to sound like, on top of what the correction makes flat. It is the
// profile's tilt, bass and treble (a headphone preset's `adjustment`, played as extra filters after the preset's; a
// measured profile's `target`, which its filters are fitted to) and the user's own filters (`customFilters`). The sound
// is the same as before targets had a name: this file only draws them as one curve and keeps the ones the user saves,
// so a target made for one output can be put on any other.

extension CalibrationTarget {
    /// The same target with shelves that change nothing left out, so two targets that sound the same compare equal.
    public var normalized: CalibrationTarget {
        CalibrationTarget(tilt: tilt, lowShelf: lowShelf.flatMap { $0.gain == 0 ? nil : $0 },
                          highShelf: highShelf.flatMap { $0.gain == 0 ? nil : $0 })
    }
}

extension CalibrationProfile {
    /// Whether Tilt, Bass and Treble change the target: a headphone preset (played on top) or a measured profile
    /// (fitted again).
    public var hasTargetShape: Bool { isAdjustable || canRefit }

    /// The target's tilt, bass and treble: a preset's adjustment, or the target a measured profile is fitted to.
    public var targetShape: CalibrationTarget {
        guard hasTargetShape else { return .flat }
        return isAdjustable ? adjustment ?? .flat : target
    }

    /// Whether the target is flat: no tilt, bass or treble, and no switched-on custom filter.
    public var hasFlatTarget: Bool {
        targetShape.isNeutral && !(customFilters ?? []).contains(where: \.isOn)
    }

    /// The target in dB: its tilt, bass and treble, then every switched-on custom filter (as wanted, whether or not
    /// they all fit beside the correction's filters). It doesn't depend on the channel or include the preamp, which
    /// only makes room for it.
    public func targetCurve(sampleRate: Double, at frequencies: [Double] = CalibrationGrid.frequencies) -> [Double] {
        let shape = targetShape
        let custom = CalibrationFilter.response(of: (customFilters ?? []).filter(\.isOn), preamp: 0, sampleRate: sampleRate,
                                                at: frequencies)
        return zip(frequencies, custom).map { shape.level(at: $0) + $1 }
    }

    /// The profile with another tilt, bass and treble: played on top of a preset, or fitted again for a measured
    /// profile (with its range and alignment; custom filters stay). Unchanged for a profile that has no target shape.
    public func retargeted(_ shape: CalibrationTarget, sampleRate: Double = 48_000) -> CalibrationProfile {
        if isAdjustable { return adjusted(shape) }
        guard canRefit else { return self }
        return refitted(target: shape.normalized, limits: limits, alignsSpeakers: alignment?.isOn ?? true,
                        sampleRate: sampleRate)
    }
}

/// A target the user saved: tilt, bass and treble, and their own filters.
public struct SavedTarget: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var shape: CalibrationTarget
    public var filters: [CalibrationFilter]

    public init(id: UUID = UUID(), name: String, shape: CalibrationTarget, filters: [CalibrationFilter]) {
        self.id = id
        self.name = name
        self.shape = shape.normalized
        self.filters = Array(filters.prefix(CalibrationProfile.maximumCustomFilters))
    }

    /// The target a profile is on now.
    public init(id: UUID = UUID(), name: String, profile: CalibrationProfile) {
        self.init(id: id, name: name, shape: profile.targetShape, filters: profile.customFilters ?? [])
    }

    /// Whether a profile is on this target: the same tilt, bass, treble and filters.
    public func matches(_ profile: CalibrationProfile) -> Bool {
        profile.targetShape.normalized == shape && (profile.customFilters ?? []) == filters
    }

    /// The profile on this target (a measured profile is fitted again; a profile without a target shape takes only
    /// the filters).
    public func applied(to profile: CalibrationProfile, sampleRate: Double = 48_000) -> CalibrationProfile {
        profile.retargeted(shape, sampleRate: sampleRate).withCustomFilters(filters)
    }
}

extension CalibrationProfile {
    /// The profile on a flat target: no tilt, bass or treble, and no custom filters.
    public func flattened(sampleRate: Double = 48_000) -> CalibrationProfile {
        SavedTarget(name: "Flat", shape: .flat, filters: []).applied(to: self, sampleRate: sampleRate)
    }
}

/// The targets the user saved, kept in `targets.json` beside the graph so any output on any setup can use them.
public struct TargetLibrary: Codable, Equatable, Sendable {
    public var targets: [SavedTarget]

    public init(targets: [SavedTarget] = []) {
        self.targets = targets
    }

    /// The saved target a profile is on (the first one, if two are the same), or nil.
    public func matching(_ profile: CalibrationProfile) -> SavedTarget? {
        targets.first { $0.matches(profile) }
    }

    /// "Flat", the saved target's name, or "Custom".
    public func name(for profile: CalibrationProfile) -> String {
        if profile.hasFlatTarget { return "Flat" }
        return matching(profile)?.name ?? "Custom"
    }

    /// Saves a target, replacing one of the same name (names are compared without case); returns it.
    @discardableResult
    public mutating func save(_ name: String, profile: CalibrationProfile) -> SavedTarget {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = index(named: name) {
            targets[index] = SavedTarget(id: targets[index].id, name: name, profile: profile)
            return targets[index]
        }
        let target = SavedTarget(name: name, profile: profile)
        targets.append(target)
        targets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return target
    }

    /// Renames a saved target; false (and nothing changes) when the name is empty or another target has it.
    @discardableResult
    public mutating func rename(_ id: UUID, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = targets.firstIndex(where: { $0.id == id }) else { return false }
        if let other = self.index(named: name), other != index { return false }
        targets[index].name = name
        targets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return true
    }

    public mutating func delete(_ id: UUID) {
        targets.removeAll { $0.id == id }
    }

    /// The saved target with a name, compared without case.
    public func index(named name: String) -> Int? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return targets.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The saved targets in a folder, or none. A file that can't be read is kept aside (targets.json.unreadable)
    /// rather than overwritten.
    public static func load(from folder: URL) -> TargetLibrary {
        let url = folder.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return TargetLibrary() }
        do {
            return try JSONDecoder().decode(TargetLibrary.self, from: data)
        } catch {
            let aside = folder.appendingPathComponent(fileName + ".unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.copyItem(at: url, to: aside)
            return TargetLibrary()
        }
    }

    public func save(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    public static let fileName = "targets.json"
}
