#!/usr/bin/env bash
# Runs the production C# deflection rules with Mono. Set MONO_ROOT for a custom Mono install.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../UnityDuelArena/Assets/Scripts"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
if [[ -n "${MONO_ROOT:-}" ]]; then
    export MONO_PATH="$MONO_ROOT/usr/lib/mono/4.5" MONO_CFG_DIR="$MONO_ROOT/etc"
    runtime=("$MONO_ROOT/usr/bin/mono-sgen")
    compiler=("${runtime[@]}" "$MONO_PATH/mcs.exe")
else
    runtime=(mono)
    compiler=(mcs)
fi
# Extract the current input contract instead of maintaining a second copy.
{
    printf 'namespace BladeRift.SF4 {\n'
    sed -n -e '/public enum MoveId$/,/^    }$/p' -e '/public enum HeroId$/,/^    }$/p' -e '/public struct FighterInputState$/,/^    }$/p' "$src/Core/SF4CombatTypes.cs"
    printf '}\n'
} > "$scratch/Types.cs"
"${compiler[@]}" -langversion:latest -out:"$scratch/ClashTests.exe" \
    "$src/Combat/SF4CourtTempo.cs" "$scratch/Types.cs" "$here/CourtTempoTests.cs"
"${runtime[@]}" "$scratch/ClashTests.exe"
"${compiler[@]}" -langversion:latest -out:"$scratch/OpponentTests.exe" \
    "$src/Combat/SF4CourtOpponent.cs" "$scratch/Types.cs" "$here/CourtOpponentTests.cs"
"${runtime[@]}" "$scratch/OpponentTests.exe"

sed -n '/private struct FighterActionBuffer$/,/^        }$/p' "$src/Combat/SF4CombatEngine.cs" > "$scratch/Buffer.cs"
sed "/PRODUCTION_BUFFER/r $scratch/Buffer.cs" "$here/CourtInputTests.cs" > "$scratch/GuardInput.cs"
"${compiler[@]}" -langversion:latest -out:"$scratch/GuardInput.exe" "$scratch/Types.cs" "$scratch/GuardInput.cs"
"${runtime[@]}" "$scratch/GuardInput.exe"
"${compiler[@]}" -langversion:latest -out:"$scratch/CutSoundTests.exe" \
    "$src/Combat/SF4CourtCutMix.cs" "$here/CourtCutSoundTests.cs"
"${runtime[@]}" "$scratch/CutSoundTests.exe"
