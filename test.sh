#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
flags=(-swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macos15.0" -module-cache-path .build/cache)
xcrun swiftc "${flags[@]}" Sources/Geometry.swift Tests/GeometryTests.swift -o .build/geometry-tests
.build/geometry-tests
xcrun swiftc "${flags[@]}" Sources/{Geometry,WindowPlan,Placement}.swift Tests/WindowPlanTests.swift -o .build/plan-tests
.build/plan-tests
xcrun swiftc "${flags[@]}" Sources/{Geometry,WindowPlan,WindowSelection}.swift Tests/WindowSelectionTests.swift -o .build/selection-tests
.build/selection-tests
xcrun swiftc "${flags[@]}" Sources/{WindowSelection,WindowRestoration}.swift Tests/WindowRestorationTests.swift -o .build/restore-tests
.build/restore-tests
xcrun swiftc "${flags[@]}" Sources/{StageGrouping,StageRecovery}.swift Tests/StageRecoveryTests.swift -o .build/recovery-tests
.build/recovery-tests
for name in StageGrouping DesktopSpaces CardStore CardGeometry; do
    xcrun swiftc "${flags[@]}" "Sources/${name}.swift" "Tests/${name}Tests.swift" -o ".build/${name}-tests"
    ".build/${name}-tests"
done
xcrun swiftc "${flags[@]}" -typecheck Sources/*.swift
echo 'Application typecheck passed'
if [[ "${1:-}" == "--ui" ]]; then
    xcrun swiftc "${flags[@]}" Sources/{PaneTheme,CardGeometry,CardStore,CardView,CardShelf,Capture}.swift \
        Tests/CardIntegrationTests.swift -o .build/card-integration-tests
    .build/card-integration-tests
    app_sources=()
    for file in Sources/*.swift; do
        if [[ "$file" != Sources/PaneFoldApp.swift ]]; then app_sources+=("$file"); fi
    done
    xcrun swiftc "${flags[@]}" "${app_sources[@]}" Tests/WindowPickerTests.swift -o .build/picker-tests
    .build/picker-tests
fi
