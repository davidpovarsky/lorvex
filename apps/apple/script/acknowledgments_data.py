#!/usr/bin/env python3
"""Deterministic third-party dependency inventory and ACKNOWLEDGMENTS rendering.

Shared by `generate_acknowledgments.py` (writes the bundled resource) and
`verify_acknowledgments.py` (fails the build when the resource has drifted
from the resolved dependency graph). External packages are read from
`Package.resolved`; the local Hanlin SDK and its vendored Swift-JSON sources
are covered separately by `LOCAL_COMPONENT_METADATA` at the reviewed SDK
revision. License texts live under `third_party_licenses/`.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LICENSE_TEXT_DIR = Path(__file__).resolve().parent / "third_party_licenses"
RESOLVED_FILES = (ROOT / "Package.resolved", ROOT / "core" / "Package.resolved")
ACKNOWLEDGMENTS_PATH = ROOT / "Sources" / "LorvexCore" / "Resources" / "ACKNOWLEDGMENTS.md"
APACHE_LICENSE_TEXT_PATH = LICENSE_TEXT_DIR / "APACHE-2.0.txt"


@dataclass(frozen=True)
class PackageLicense:
    """Static license metadata for one resolved SwiftPM dependency.

    `spdx` is the identifier reproduced in the generated document. `extra_text_file`
    (relative to `third_party_licenses/`) holds the package's own verbatim
    LICENSE/NOTICE text — required for every non-Apache-2.0 package (MIT/BSD
    text carries the copyright line itself) and for any Apache-2.0 package that
    ships a NOTICE file (Apache-2.0 section 4(d) requires reproducing it).
    `None` only for Apache-2.0 packages confirmed to ship no NOTICE file, where
    the shared Apache-2.0 appendix text alone satisfies the license.

    `needs_apache_appendix` marks a package whose full Apache-2.0 legal terms
    are supplied only by the shared appendix (`extra_text_file` is either
    `None` or a NOTICE-only excerpt). `swift-sdk`'s own LICENSE file already
    reproduces the complete Apache-2.0 text itself, so it is `False` there —
    listing it as appendix-covered would misattribute the Swift.org runtime
    library exception appended to the shared appendix text to a non-Swift.org
    project.
    """

    display_name: str
    spdx: str
    extra_text_file: str | None
    extra_text_label: str | None = None
    needs_apache_appendix: bool = False


# Keyed by the SwiftPM "identity" field in Package.resolved. Every identity
# resolved by either `Package.resolved` file must have an entry here or
# `verify_acknowledgments.py` fails the build — this is the single place a
# dependency add/bump/removal must be reflected.
PACKAGE_METADATA: dict[str, PackageLicense] = {
    "zmanim-ios": PackageLicense(
        display_name="Zmanim Today Environment",
        spdx="MIT AND Apache-2.0",
        extra_text_file="ZmanimTodayEnvironment.LICENSE.txt",
        extra_text_label="Original bundled component licenses",
    ),
    "task-visualization-kit": PackageLicense(
        display_name="TaskVisualizationKit",
        spdx="MIT",
        extra_text_file="TaskVisualizationKit.LICENSE.txt",
        extra_text_label="License",
    ),
    "swiftflow": PackageLicense(
        display_name="SwiftFlow",
        spdx="MIT",
        extra_text_file="SwiftFlow.LICENSE.txt",
        extra_text_label="License and notices",
    ),
    "advancedkanban": PackageLicense(
        display_name="AdvancedKanban",
        spdx="MIT",
        extra_text_file="AdvancedKanban.LICENSE.txt",
        extra_text_label="License and notices",
    ),
    "forcegraph": PackageLicense(
        display_name="ForceGraph",
        spdx="MIT AND ISC",
        extra_text_file="ForceGraph.LICENSE-NOTICE.txt",
        extra_text_label="License and notices",
    ),
    "equatable": PackageLicense(
        display_name="Equatable",
        spdx="Apache-2.0",
        extra_text_file="equatable.LICENSE.txt",
        extra_text_label="License",
    ),
    "eventsource": PackageLicense(
        display_name="eventsource",
        spdx="MIT",
        extra_text_file="eventsource.LICENSE.txt",
        extra_text_label="License",
    ),
    "grdb.swift": PackageLicense(
        display_name="GRDB.swift",
        spdx="MIT",
        extra_text_file="GRDB.swift.LICENSE.txt",
        extra_text_label="License",
    ),
    "hanlin-streaming-markdown": PackageLicense(
        display_name="hanlin-streaming-markdown",
        spdx="MIT",
        extra_text_file="hanlin-streaming-markdown.LICENSE.txt",
        extra_text_label="License",
    ),
    "highlightswift": PackageLicense(
        display_name="HighlightSwift",
        spdx="MIT AND BSD-3-Clause",
        extra_text_file="HighlightSwift.LICENSE.txt",
        extra_text_label="Licenses (HighlightSwift and bundled Highlight.js)",
    ),
    "iosmath": PackageLicense(
        display_name="iosMath",
        spdx="MIT AND LPPL-1.3c-or-later",
        extra_text_file="iosMath.LICENSE.txt",
        extra_text_label="License and Latin Modern Math font notices (GUST Font License)",
    ),
    "opentelemetry-swift-core": PackageLicense(
        display_name="OpenTelemetry Swift Core",
        spdx="Apache-2.0",
        extra_text_file="opentelemetry-swift-core.LICENSE.txt",
        extra_text_label="License",
    ),
    "swift-ai-sdk": PackageLicense(
        display_name="swift-ai-sdk",
        spdx="Apache-2.0",
        extra_text_file="swift-ai-sdk.LICENSE.txt",
        extra_text_label="License",
    ),
    "swift-argument-parser": PackageLicense(
        display_name="swift-argument-parser",
        spdx="Apache-2.0",
        extra_text_file=None,
        needs_apache_appendix=True,
    ),
    "swift-atomics": PackageLicense(
        display_name="swift-atomics",
        spdx="Apache-2.0",
        extra_text_file=None,
        needs_apache_appendix=True,
    ),
    "swift-cmark": PackageLicense(
        display_name="swift-cmark",
        spdx="BSD-2-Clause",
        extra_text_file="swift-cmark.LICENSE.txt",
        extra_text_label="License",
    ),
    "swift-collections": PackageLicense(
        display_name="swift-collections",
        spdx="Apache-2.0",
        extra_text_file=None,
        needs_apache_appendix=True,
    ),
    "swift-log": PackageLicense(
        display_name="swift-log",
        spdx="Apache-2.0",
        extra_text_file="swift-log.NOTICE.txt",
        extra_text_label="NOTICE",
        needs_apache_appendix=True,
    ),
    "swift-markdown": PackageLicense(
        display_name="swift-markdown",
        spdx="Apache-2.0",
        extra_text_file="swift-markdown.NOTICE.txt",
        extra_text_label="NOTICE",
        needs_apache_appendix=True,
    ),
    "swift-nio": PackageLicense(
        display_name="swift-nio",
        spdx="Apache-2.0",
        extra_text_file="swift-nio.NOTICE.txt",
        extra_text_label="NOTICE",
        needs_apache_appendix=True,
    ),
    "swift-sdk": PackageLicense(
        display_name="swift-sdk (Model Context Protocol)",
        spdx="Apache-2.0 OR MIT",
        extra_text_file="swift-sdk.LICENSE.txt",
        extra_text_label="License",
    ),
    "swift-syntax": PackageLicense(
        display_name="swift-syntax",
        spdx="Apache-2.0",
        extra_text_file=None,
        needs_apache_appendix=True,
    ),
    "swift-system": PackageLicense(
        display_name="swift-system",
        spdx="Apache-2.0",
        extra_text_file=None,
        needs_apache_appendix=True,
    ),
    "swiftui-shimmer": PackageLicense(
        display_name="SwiftUI-Shimmer",
        spdx="MIT",
        extra_text_file="SwiftUI-Shimmer.LICENSE.txt",
        extra_text_label="License",
    ),
}


# Reviewed original rich documents and input/save/hydration fixes. Licenses and
# third-party notices are preserved; Catalyst-only package edges and upstream
# platform guards use the reviewed canonical dependency revisions.
# 53492f1a changes original presentation lifecycle and accessibility; licenses/dependencies are unchanged.
LOCAL_SDK_REVISION = "53492f1a3bdc837e8d507968326e5e803566cf4b"
LOCAL_SDK_LOCK_PATH = ROOT.parents[1] / "HanlinSDK.lock.json"
LOCAL_SDK_REPOSITORY = "https://github.com/davidpovarsky/hanlin-ai"

# These paths belong to the local SDK checkout, not external Package.resolved pins.
LOCAL_COMPONENT_METADATA: dict[str, PackageLicense] = {
    "LICENSE": PackageLicense(
        display_name="Hanlin SDK",
        spdx="MIT",
        extra_text_file="HanlinSDK.LICENSE.txt",
        extra_text_label="License",
    ),
    "Packages/HanlinAgentSDK/Vendor/Swift-JSON": PackageLicense(
        display_name="Swift-JSON (including RhoeJSON)",
        spdx="Apache-2.0",
        extra_text_file="Swift-JSON.LICENSE-NOTICE.txt",
        extra_text_label="License and RhoeJSON NOTICE",
    ),
}


@dataclass(frozen=True)
class ResolvedPackage:
    identity: str
    version: str
    location: str


def load_resolved_packages(paths: tuple[Path, ...] = RESOLVED_FILES) -> dict[str, ResolvedPackage]:
    """Union of every pin across `paths`, keyed by identity.

    Raises `ValueError` if the same identity resolves to two different
    versions across the files (it must be pinned identically everywhere it is
    reachable, since SwiftPM links a single copy into the final app).
    """
    resolved: dict[str, ResolvedPackage] = {}
    for path in paths:
        if not path.is_file():
            raise FileNotFoundError(f"Package.resolved not found: {path}")
        data = json.loads(path.read_text(encoding="utf-8"))
        for pin in data.get("pins", []):
            identity = pin.get("identity")
            state = pin.get("state", {})
            version = state.get("version") or state.get("revision")
            location = pin.get("location", "")
            if not isinstance(identity, str) or not identity:
                raise ValueError(f"{path} has a pin with no identity: {pin!r}")
            if not isinstance(version, str) or not version:
                raise ValueError(f"{path} pin {identity!r} has no version/revision: {pin!r}")
            existing = resolved.get(identity)
            if existing is not None and existing.version != version:
                raise ValueError(
                    f"{identity!r} resolves to conflicting versions across "
                    f"{RESOLVED_FILES}: {existing.version!r} vs {version!r}"
                )
            resolved[identity] = ResolvedPackage(identity=identity, version=version, location=location)
    return resolved


def render_acknowledgments(resolved: dict[str, ResolvedPackage]) -> str:
    """Render the bundled ACKNOWLEDGMENTS.md text deterministically.

    Fails loudly (raises `KeyError`) rather than silently omitting a package
    when `resolved` contains an identity `PACKAGE_METADATA` does not describe —
    every currently-linked dependency must have reviewed license metadata
    before it can ship.
    """
    apache_text = APACHE_LICENSE_TEXT_PATH.read_text(encoding="utf-8").strip()
    sdk_revision = json.loads(LOCAL_SDK_LOCK_PATH.read_text(encoding="utf-8")).get("revision")
    if sdk_revision != LOCAL_SDK_REVISION:
        raise ValueError(
            "Local SDK license metadata must be reviewed for HanlinSDK.lock.json "
            f"revision {sdk_revision!r}; reviewed revision is {LOCAL_SDK_REVISION}"
        )

    lines: list[str] = []
    lines.append("# Third-Party Acknowledgments")
    lines.append("")
    lines.append(
        "Lorvex for Apple platforms is Apache-2.0 licensed and built with the "
        "following third-party software. This document is generated by "
        "`script/generate_acknowledgments.py` from the resolved SwiftPM "
        "dependency graph (`Package.resolved`), the separately reviewed local SDK "
        "components, and their LICENSE / NOTICE files — do not hand-edit it; "
        "regenerate it instead."
    )
    lines.append("")

    for identity in sorted(resolved):
        package = resolved[identity]
        metadata = PACKAGE_METADATA[identity]
        lines.append(f"## {metadata.display_name} {package.version}")
        lines.append("")
        lines.append(f"- Repository: {package.location}")
        lines.append(f"- License: {metadata.spdx}")
        lines.append("")
        if metadata.extra_text_file:
            extra_text = (LICENSE_TEXT_DIR / metadata.extra_text_file).read_text(encoding="utf-8").strip()
            lines.append(f"### {metadata.extra_text_label}")
            lines.append("")
            lines.append("```")
            lines.append(extra_text)
            lines.append("```")
            lines.append("")
        if metadata.needs_apache_appendix:
            lines.append(
                "Licensed under the Apache License, Version 2.0; the full license "
                "text is reproduced once in the appendix below rather than per "
                "package."
            )
            lines.append("")

    lines.append("## Local SDK and vendored components")
    lines.append("")
    lines.append(
        "The following components are included through the local Hanlin SDK "
        "checkout and are not external SwiftPM dependency pins."
    )
    lines.append("")
    lines.append(f"- SDK revision: {LOCAL_SDK_REVISION}")
    lines.append("")
    for source_path, metadata in LOCAL_COMPONENT_METADATA.items():
        source_kind = "blob" if source_path == "LICENSE" else "tree"
        lines.append(f"### {metadata.display_name}")
        lines.append("")
        lines.append(
            f"- Source: {LOCAL_SDK_REPOSITORY}/{source_kind}/{LOCAL_SDK_REVISION}/{source_path}"
        )
        lines.append(f"- License: {metadata.spdx}")
        lines.append("")
        lines.append(f"#### {metadata.extra_text_label}")
        lines.append("")
        lines.append("```")
        lines.append(
            (LICENSE_TEXT_DIR / metadata.extra_text_file).read_text(encoding="utf-8").strip()
        )
        lines.append("```")
        lines.append("")

    lines.append("## Appendix: Apache License, Version 2.0")
    lines.append("")
    lines.append(
        "The following packages are licensed under the Apache License, Version "
        "2.0, whose full text (including the Swift.org runtime library "
        "exception these packages carry) is reproduced once here rather than "
        "once per package: "
        + ", ".join(
            sorted(
                PACKAGE_METADATA[identity].display_name
                for identity in resolved
                if PACKAGE_METADATA[identity].needs_apache_appendix
            )
        )
        + "."
    )
    lines.append("")
    lines.append("```")
    lines.append(apache_text)
    lines.append("```")
    lines.append("")

    return "\n".join(lines)


def known_identities_missing_metadata(resolved: dict[str, ResolvedPackage]) -> list[str]:
    return sorted(set(resolved) - set(PACKAGE_METADATA))


def stale_metadata_identities(resolved: dict[str, ResolvedPackage]) -> list[str]:
    return sorted(set(PACKAGE_METADATA) - set(resolved))
