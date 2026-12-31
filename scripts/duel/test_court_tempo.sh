#!/usr/bin/env bash
# Runs the production C# Sekiro deflection/tempo/opponent/input rules with Mono or .NET SDK.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../UnityDuelArena/Assets/Scripts"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT

# Extract the current input contract instead of maintaining a second copy.
{
    printf 'namespace BladeRift.SF4 {\n'
    sed -n -e '/public enum MoveId$/,/^    }$/p' -e '/public enum HeroId$/,/^    }$/p' -e '/public struct FighterInputState$/,/^    }$/p' "$src/Core/SF4CombatTypes.cs"
    printf '}\n'
} > "$scratch/Types.cs"

sed -n '/private struct FighterActionBuffer$/,/^        }$/p' "$src/Combat/SF4CombatEngine.cs" > "$scratch/Buffer.cs"
sed "/PRODUCTION_BUFFER/r $scratch/Buffer.cs" "$here/CourtInputTests.cs" > "$scratch/GuardInput.cs"

if command -v mcs >/dev/null 2>&1 && command -v mono >/dev/null 2>&1; then
    if [[ -n "${MONO_ROOT:-}" ]]; then
        export MONO_PATH="$MONO_ROOT/usr/lib/mono/4.5" MONO_CFG_DIR="$MONO_ROOT/etc"
        runtime=("$MONO_ROOT/usr/bin/mono-sgen")
        compiler=("${runtime[@]}" "$MONO_PATH/mcs.exe")
    else
        runtime=(mono)
        compiler=(mcs)
    fi
    "${compiler[@]}" -langversion:latest -out:"$scratch/ClashTests.exe" \
        "$src/Combat/SF4CourtTempo.cs" "$scratch/Types.cs" "$here/CourtTempoTests.cs"
    "${runtime[@]}" "$scratch/ClashTests.exe"
    "${compiler[@]}" -langversion:latest -out:"$scratch/OpponentTests.exe" \
        "$src/Combat/SF4CourtOpponent.cs" "$scratch/Types.cs" "$here/CourtOpponentTests.cs"
    "${runtime[@]}" "$scratch/OpponentTests.exe"
    "${compiler[@]}" -langversion:latest -out:"$scratch/GuardInput.exe" "$scratch/Types.cs" "$scratch/GuardInput.cs"
    "${runtime[@]}" "$scratch/GuardInput.exe"
    exit 0
fi

DOTNET_BIN="$(command -v dotnet || true)"
if [[ -z "$DOTNET_BIN" && -x /usr/lib/dotnet/dotnet ]]; then
    DOTNET_BIN=/usr/lib/dotnet/dotnet
fi
if [[ -z "$DOTNET_BIN" ]]; then
    echo "ERROR: neither mono/mcs nor dotnet SDK found" >&2
    exit 1
fi

TFM="net8.0"
if ! "$DOTNET_BIN" --list-sdks | grep -q '^8\.'; then
    MAJOR="$("$DOTNET_BIN" --list-sdks | head -n1 | cut -d. -f1)"
    TFM="net${MAJOR}.0"
fi

run_suite() {
    local name="$1"; shift
    local dir="$scratch/$name"
    mkdir -p "$dir"
    for f in "$@"; do cp "$f" "$dir/"; done
    cat > "$dir/$name.csproj" <<EOF
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>${TFM}</TargetFramework>
    <LangVersion>latest</LangVersion>
    <ImplicitUsings>disable</ImplicitUsings>
    <Nullable>disable</Nullable>
    <WarningLevel>0</WarningLevel>
  </PropertyGroup>
</Project>
EOF
    echo "=== Running $name ($TFM) ==="
    "$DOTNET_BIN" run --project "$dir/$name.csproj" --nologo -v quiet
}

run_suite CourtTempoTests "$src/Combat/SF4CourtTempo.cs" "$scratch/Types.cs" "$here/CourtTempoTests.cs"
run_suite CourtOpponentTests "$src/Combat/SF4CourtOpponent.cs" "$scratch/Types.cs" "$here/CourtOpponentTests.cs"
run_suite CourtInputTests "$scratch/Types.cs" "$scratch/GuardInput.cs"
