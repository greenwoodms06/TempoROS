#!/bin/bash

# Prints the folder of the project's Unreal Engine (the one that holds Engine). Works on Windows, Mac, and Linux.
# The .uproject's EngineAssociation says which engine that is:
#   a version (5.9)    the first of these whose Build.version says that version: UE_ROOT, the Epic Games Launcher's
#                      list, and on Windows the registry and the launcher's default folder. None: an error that
#                      names all of them. On Linux there is only UE_ROOT.
#   any other name     a custom build: on Windows the registry's entry for that name, else UE_ROOT as it is.
# A UE_ROOT that is passed over, or could not be checked, is named in one line on stderr.

set -e

# Check for jq
if ! which jq &> /dev/null; then
    echo "Couldn't find jq"
    if [[ "$OSTYPE" = "msys"* || "$OSTYPE" = "cygwin"* ]]; then
        echo "Install (on Windows): curl -L -o /usr/bin/jq.exe https://github.com/stedolan/jq/releases/latest/download/jq-win64.exe)"
    elif [[ "$OSTYPE" = "darwin"* ]]; then
        echo "Install (on Mac): brew install jq"
    elif [[ "$OSTYPE" = "linux-gnu"* ]]; then
        echo "Install (on Linux): sudo apt-get install jq"
    fi
    UNSUCCESSFUL_EXIT 1
fi

# Function to find .uproject file
FIND_UPROJECT_FILE() {
    SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
    PROJECT_ROOT=$("$SCRIPT_DIR"/FindProjectRoot.sh)

    local search_path="$PROJECT_ROOT"

    if [[ -f "$search_path" && "$search_path" == *.uproject ]]; then
        echo "$search_path"
        return 0
    fi

    local UPROJECT_FILEs=()
    while IFS= read -r -d '' uproject_file; do
        UPROJECT_FILEs+=("$uproject_file")
    done < <(find "$search_path" -maxdepth 1 -name "*.uproject" -print0 2>/dev/null)

    if [[ ${#UPROJECT_FILEs[@]} -eq 0 ]]; then
        echo "Error: No .uproject file found in $search_path" >&2
        exit 1
    elif [[ ${#UPROJECT_FILEs[@]} -gt 1 ]]; then
        echo "Error: Multiple .uproject files found in $search_path" >&2
        echo "Please specify which one to use:" >&2
        printf '%s\n' "${UPROJECT_FILEs[@]}" >&2
        exit 1
    fi

    echo "${UPROJECT_FILEs[0]}"
}

# Prints the .uproject's EngineAssociation (empty when it has none). A file that can't be read is an error.
EXTRACT_ENGINE_ASSOCIATION() {
    local ENGINE_ASSOC
    if ! ENGINE_ASSOC=$(jq -r '.EngineAssociation // ""' "$1"); then
        echo "Error: could not read $1 (it must be JSON in UTF-8)" >&2
        exit 1
    fi
    echo "${ENGINE_ASSOC%$'\r'}"
}

# Prints the version (5.9) that an engine folder's Build.version states, or nothing when it is no engine's folder.
ENGINE_VERSION() {
    local BUILD_VERSION="$1/Engine/Build/Build.version"
    if [[ -f "$BUILD_VERSION" ]]; then
        jq -r '"\(.MajorVersion).\(.MinorVersion)"' "$BUILD_VERSION" 2>/dev/null | tr -d '\r'
    fi
}

# Function to get the Epic Games engine registry path based on OS
GET_REGISTRY_PATH() {
    if [[ "$OSTYPE" = "msys"* || "$OSTYPE" = "cygwin"* ]]; then
        # Possible LauncherInstalled.dat locations on Windows (may not always exist)
        local POSSIBLE_PATHS=(
            "$APPDATA/Epic/UnrealEngineLauncher/LauncherInstalled.dat"
            "$ProgramData/Epic/UnrealEngineLauncher/LauncherInstalled.dat"
        )
        for PATH in "${POSSIBLE_PATHS[@]}"; do
            if [[ -f "$PATH" ]]; then
                echo "$PATH"
                return 0
            fi
        done
        echo "" # Not found
    elif [[ "$OSTYPE" = "darwin"* ]]; then
        echo "$HOME/Library/Application Support/Epic/UnrealEngineLauncher/LauncherInstalled.dat"
    elif [[ "$OSTYPE" = "linux-gnu"* ]]; then
        echo "Error: UE_ROOT environment variable must be explicitly set on Linux"
        exit 1
    else
        echo "Error: Unsupported operating system: $(uname -s)" >&2
        exit 1
  fi
}

# Function to parse LauncherInstalled.dat file
PARSE_LAUNCHER_INSTALLED() {
    local DAT_FILE="$1"
    local ENGINE_ID="$2"
    
    if [[ ! -f "$DAT_FILE" ]]; then
        return 1
    fi
    
    # Parse the JSON-like structure in LauncherInstalled.dat
    # Look for InstallationList entries with matching AppName
    # Try using jq first (most robust)
    if command -v jq >/dev/null 2>&1; then
        ENGINE_PATH=$(jq -r --arg ENGINE_ID "$ENGINE_ID" '
            .InstallationList[]?
            | select(.AppName == $ENGINE_ID)
            | .InstallLocation // empty
        ' "$DAT_FILE" 2>/dev/null | tr -d '\r' | head -1)
    fi
    
    if [[ -n "$ENGINE_PATH" && -d "$ENGINE_PATH" ]]; then
        echo "$ENGINE_PATH"
        return 0
    fi
    
    return 1
}

# Prints a string value of the Windows registry (names ignore case, as there), or nothing.
REGISTRY_VALUE() {
    # The whole key is read, not one value with /v: Git Bash would turn /v into a path.
    reg.exe query "$1" 2>/dev/null | tr -d '\r' | NAME="$2" awk '
        BEGIN { START = "    " tolower(ENVIRON["NAME"]) "    reg_sz    " }
        index(tolower($0), START) == 1 { print substr($0, length(START) + 1) }'
}

# Prints the engines this computer has for an EngineAssociation, one "<where it is listed>|<folder>" per line, in the
# order to try them. A place that lists none has an empty folder.
INSTALLED_ENGINES() {
    local ENGINE_ASSOC="$1"
    local IS_VERSION="$2"

    if [[ "$OSTYPE" = "linux-gnu"* ]]; then
        return 0
    fi

    if [[ -n "$IS_VERSION" ]]; then
        local LAUNCHER_LIST
        LAUNCHER_LIST=$(GET_REGISTRY_PATH)
        echo "the Epic Games Launcher's list|$(PARSE_LAUNCHER_INSTALLED "$LAUNCHER_LIST" "UE_$ENGINE_ASSOC")"
    fi
    if [[ "$OSTYPE" = "msys"* || "$OSTYPE" = "cygwin"* ]]; then
        if [[ -n "$IS_VERSION" ]]; then
            echo "the registry (HKLM)|$(REGISTRY_VALUE "HKLM\\SOFTWARE\\EpicGames\\Unreal Engine\\$ENGINE_ASSOC" InstalledDirectory)"
        fi
        if [[ -n "$ENGINE_ASSOC" ]]; then
            echo "the registry (HKCU, Builds)|$(REGISTRY_VALUE 'HKCU\SOFTWARE\Epic Games\Unreal Engine\Builds' "$ENGINE_ASSOC")"
        fi
        if [[ -n "$IS_VERSION" ]]; then
            echo "the launcher's default folder|${ProgramW6432:-$PROGRAMFILES}\\Epic Games\\UE_$ENGINE_ASSOC"
        fi
    fi
}

# Function to validate engine installation
VALIDATE_ENGINE_PATH() {
    local ENGINE_PATH="$1"
    
    if [[ ! -d "$ENGINE_PATH" ]]; then
        return 1
    fi
    
    # Check for key engine files/directories
    local KEY_PATHS=(
        "Engine/Binaries"
        "Engine/Build"
        "Engine/Config"
    )

    for key_path in "${KEY_PATHS[@]}"; do
        if [[ ! -d "$ENGINE_PATH/$key_path" ]]; then
            return 1
        fi
    done
    
    return 0
}

# Main execution
main() {
    local UPROJECT_FILE ENGINE_ASSOCIATION INSTALLED
    UPROJECT_FILE=$(FIND_UPROJECT_FILE)
    ENGINE_ASSOCIATION=$(EXTRACT_ENGINE_ASSOCIATION "$UPROJECT_FILE")

    if [[ -z "${UE_ROOT:-}" && "$OSTYPE" = "linux-gnu"* ]]; then
        echo "UE_ROOT environment variable must be explicitly set on Linux" >&2
        exit 1
    fi

    local WANT=""
    if [[ "$ENGINE_ASSOCIATION" =~ ^[0-9]+\.[0-9]+$ ]]; then
        WANT="$ENGINE_ASSOCIATION"
    fi
    local PROJECT_NEEDS="${UPROJECT_FILE##*/} is for ${WANT:+Unreal }${ENGINE_ASSOCIATION:-an unnamed custom build}"

    local ENGINE_PATH="" LOOKED_AT="" WHERE FOLDER GOT
    local UE_ROOT_IS="not set"
    if [[ -n "${UE_ROOT:-}" ]]; then
        GOT=$(ENGINE_VERSION "$UE_ROOT")
        UE_ROOT_IS="$UE_ROOT, ${GOT:+Unreal }${GOT:-not an engine folder}"
        if [[ -n "$WANT" && "$GOT" = "$WANT" ]]; then
            ENGINE_PATH="$UE_ROOT"
        fi
    fi

    if [[ -z "$ENGINE_PATH" ]]; then
        INSTALLED=$(INSTALLED_ENGINES "$ENGINE_ASSOCIATION" "$WANT")
        while IFS='|' read -r WHERE FOLDER; do
            [[ -n "$WHERE" ]] || continue
            GOT=""
            if [[ -n "$FOLDER" ]]; then
                GOT=$(ENGINE_VERSION "$FOLDER")
            fi
            if [[ -n "$GOT" && ( -z "$WANT" || "$GOT" = "$WANT" ) ]]; then
                ENGINE_PATH="$FOLDER"
                if [[ -n "${UE_ROOT:-}" ]]; then
                    echo "UE_ROOT ($UE_ROOT_IS) is passed over: $PROJECT_NEEDS. Using $FOLDER, from $WHERE" >&2
                fi
                break
            fi
            LOOKED_AT+="  $WHERE: ${FOLDER:-none}${FOLDER:+, ${GOT:+Unreal }${GOT:-not an engine folder}}"$'\n'
        done <<< "$INSTALLED"
    fi

    if [[ -z "$ENGINE_PATH" && -z "$WANT" && -n "${UE_ROOT:-}" ]]; then
        ENGINE_PATH="$UE_ROOT"
        echo "Using UE_ROOT ($UE_ROOT_IS): $PROJECT_NEEDS, so its version could not be checked" >&2
    fi

    if [[ -z "$ENGINE_PATH" ]]; then
        echo "Error: Could not find the project's engine: $PROJECT_NEEDS. Looked at:" >&2
        printf '  UE_ROOT: %s\n%s' "$UE_ROOT_IS" "$LOOKED_AT" >&2
        echo "Install it with the Epic Games Launcher, or set UE_ROOT to its folder (the one that holds Engine)" >&2
        exit 1
    fi
    
    if ! VALIDATE_ENGINE_PATH "$ENGINE_PATH"; then
        echo "Error: Found engine path but installation appears incomplete: $ENGINE_PATH" >&2
        exit 1
    fi
    
    echo "$ENGINE_PATH"
}

# Run main function with all arguments
main "$@"
