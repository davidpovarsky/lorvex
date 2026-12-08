# Lorvex stable Flow canvas source intake

## Candidate and evidence boundary

This intake starts at Lorvex `812301eff176579daeff0383127ff458e68656d8`
and adopts original TaskVisualizationKit
`0c7bb1da9bf616249b66cce8d75539dcc95fecb4` from
`3059eb394d5c24594a203bd8fd09d61d34796fcf`.
It is source-reviewed only: Apple resolution, a combined signed build and
Lorvex native acceptance are still pending. All previous 039/3fc native
failures and frozen products remain separate evidence.

The changes are deliberately separated:

- `14396a382bf079557ddeefb849f8c0eac5b40644`: four Kit revision inputs and
  the original regenerated acknowledgments revision heading.
- `6dfd5841a2905d6a9049729b01dd2f8e612f0c55`: retain footer/overlay frames
  from the Interaction test's existing snapshot. No added query, action,
  wait, assertion or timeout.
- `3fb3d5afce975e02e8742d350b53e574ee5305e6`: exact previously reviewed
  Workspace fixture from 3fc, including canonical edge identity and real
  native-menu scrolling within the original overall five seconds.
- `a0974eea2c1014b65464ccc220785c6674564eaf`: the three original Lorvex host files connect the original
  footer measurement to placement of the existing Hanlin launcher.

## Shared source review

The entire 3059-to-0c7 delta was reviewed. The original selection footer is
an overlay on the full canvas; selecting a task no longer removes footer
height from that canvas. Original MiniMap and Controls retain their sizes
and physical corners while avoiding independent measured footer/launcher
rectangles with actual pixel clearance. Insufficient room is not hidden
by clipping or shrinking controls.

Both TaskWorkspaceView initializers retain the original action contract
and add a default-nil `onBottomControlsFrameChange` callback. Actual footer
or Graph disappearance clears the frame. Re-enabling a nil callback
explicitly republishes the retained frame without remounting the Graph.
The Kit Package.swift, Package.resolved and license are unchanged.

The existing original 14 geometry XCTest methods passed at this Kit
revision (receipt SHA256
`c69825a1396c7023594c41e483a8e3bc4a061f3f36c03f243f2148a5e9e9e290`).
GSD's English iPad original Flow case passed its three launcher styles
(native receipt `3e71bad752a4350d7ebc3dfa7c2100f82ef8e0d2cd78de844f8d97d145904e53`,
independent intake `b8d5a4c196310b046eb5316bb0e36554178576e16e39c12e4a19ce5c8726e675`).
Those results do not constitute Lorvex, Hebrew, phone or full-suite acceptance.

## Original Lorvex host

All geometry is physical global geometry: the root overlay container,
the original launcher's measured size and the original footer frame.
The existing horizontal inset and compact/regular base padding remain
18 and 90/24. Layout direction determines physical trailing; pixelLength
provides clearance. Lift is bounded by actual available height. The
calculation uses the unshifted container and launcher size, so its own
shifted y-coordinate cannot feed back into the next padding. It changes
only placement of the original launcher, without reserving canvas space.

A transient geometry admission binds an owner UUID to the existing store,
account generation, root task and list scope. It starts on appearance,
rotates on scope change or entry into Matrix, and ends on disappearance.
Returning from Matrix retains that owner while the original Kit replays
its frame. Stale owners cannot clear a newer owner's frame. Non-nil reports
also require the original current-scope/load admission. Embedded workspaces,
Matrix, hidden launchers and toolbar launchers do not report an obstruction.
The existing shared view identity, zoom, pan, selection, actions and save
coordinators are unchanged.

Root and independent peers reviewed the full host diff and corrected an
initial reset-on-Matrix-return ordering risk before publication. Accepted
host diff SHA256:
`eed8eca70a7f9485f6f6e787a394a102e8663ce26d079882c2f666e8a5af123c`.
Independent full peer receipt SHA256:
`32999dce67282d1c0b9c17b2f700f02d34997ae35b46112a9deb4fb93ba55261`.

## Preserved gates

Both resolver-produced originHash values are preserved for the actual
Apple resolver to update. No other dependency revision or SDK source was
changed. The original acknowledgments verifier covers 24 dependencies.
The exact Workspace fixture SHA256 is
`cc1175f4de162c24008f6c8b711aefb2c3c6fb1f2f19576e6929dc15fa9851fc`.
The Interaction delta only records already-captured geometry; its legacy
whole-workspace/Hanlin containment assertion remains unchanged.

The later Workspace graph-opening failure, original Interaction geometry
failure, QuickComposer process death and Rich idle/Done failures remain
open until their own source-bound native evidence establishes the outcome.
No previously failed assertion is relabeled as harmless by this intake.
