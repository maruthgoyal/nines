#!/bin/zsh
# Builds the figure tool for macOS from the app's own source and runs it.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -suppress-warnings -swift-version 5 Shared/FigureLook.swift App/Figure/Rig.swift App/Figure/Skin.swift App/Figure/Gear.swift App/Figure/Movements.swift App/Figure/GentleMovements.swift App/Figure/CardioMovements.swift App/Figure/GymMovements.swift App/Figure/FigureScene.swift App/Figure/Framing.swift App/Figure/Drill.swift App/Figure/DrillCheck.swift App/Figure/DrillContact.swift App/Figure/MotionCheck.swift Tools/figure/main.swift -o build/figure
cp App/Resources/gym.json build/   # Where the tool looks for what the app has in its bundle.
build/figure "$@"
