{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  # Find BTRFS filesystem by label
  device = "/dev/disk/by-label/nixos";

  # Use standard crypted device name since we're using nixos label
  luksDeviceName = "crypted";
  deviceDependency = "dev-mapper-${luksDeviceName}.device";
  snapshotsSubvolumeName = "@snapshots";

  # Import root persistence paths
  paths = import "${self}/paths.nix" self;
  rootPaths = import "${paths.lib}/root-persistence.nix" { };

  pathsToKeep = ''"${lib.strings.concatStringsSep " " config.impermanence.persistPaths}"'';

  # Use configured subvolumes instead of trying to extract from disko
  subvolumes = config.impermanence.subvolumes;

  # Function to check if a subvolume should never be reset
  isProtectedSubvolume =
    name:
    name == "@nix" || name == "@snapshots" || name == "@old_roots" || lib.hasInfix ".snapshots" name;

  getResetSubvolumes =
    let
      resetSubvols = lib.filterAttrs (
        name: subvol:
        # If resetSubvolumes is empty, reset all except protected subvolumes
        # Otherwise only reset specified subvolumes (but still protect critical ones)
        if config.impermanence.resetSubvolumes == [ ] then
          !isProtectedSubvolume name
        else
          lib.elem name config.impermanence.resetSubvolumes && !isProtectedSubvolume name
      ) subvolumes;
    in
    lib.strings.concatStringsSep " " (
      lib.mapAttrsToList (name: subvol: "${name}=${subvol.mountpoint}") resetSubvols
    );

  subvolumeNameMountPointPairs = ''"${getResetSubvolumes}"'';

in
{
  # Define the impermanence options
  options.impermanence = {
    enable = lib.mkEnableOption "Enable BTRFS impermanence with automatic reset";

    persistPaths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = rootPaths.rootPersistPaths;
      description = "Paths to persist across impermanence resets";
    };

    resetSubvolumes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ]; # Empty list means reset all except protected subvolumes
      description = "List of subvolume names to reset. Empty list resets all except @nix, @snapshots, and any subvolume containing '.snapshots' (which should never be reset).";
    };

    keepOldRoots = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 2;
      description = "Number of read-only pre-reset snapshots to keep in @old_roots/<subvolume> (0 disables old root snapshots).";
    };

    subvolumes = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            mountpoint = lib.mkOption {
              type = lib.types.str;
              description = "Mount point for the subvolume";
            };
          };
        }
      );
      default = { };
      example = {
        "@home" = {
          mountpoint = "/home";
        };
        "@var" = {
          mountpoint = "/var";
        };
        "@tmp" = {
          mountpoint = "/tmp";
        };
      };
      description = "Subvolumes configuration with their mount points";
    };

  };

  config = lib.mkIf (config.impermanence.enable && subvolumes != { }) {
    # Mark reset subvolumes as needed for boot
    fileSystems = lib.mkMerge (
      let
        resetSubvols = lib.filterAttrs (
          name: subvol:
          # If resetSubvolumes is empty, reset all except protected subvolumes
          # Otherwise only reset specified subvolumes (but still protect critical ones)
          if config.impermanence.resetSubvolumes == [ ] then
            !isProtectedSubvolume name
          else
            lib.elem name config.impermanence.resetSubvolumes && !isProtectedSubvolume name
        ) subvolumes;
      in
      lib.mapAttrsToList (name: subvol: {
        "${subvol.mountpoint}".neededForBoot = lib.mkForce true;
      }) resetSubvols
    );

    boot.nixStoreMountOpts = [ "ro" ]; # Mount Nix store read-only
    boot.tmp.useTmpfs = true;

    boot.initrd = {
      supportedFilesystems = [ "btrfs" ];
      systemd = {
        extraBin = {
          btrfs = "${pkgs.btrfs-progs}/bin/btrfs";
          find = "${pkgs.findutils}/bin/find";
          file = "${pkgs.file}/bin/file";
          awk = "${pkgs.gawk}/bin/awk";
        };
        services.immutability = {
          description = "Factory resets BTRFS subvolumes. Intentionally preserved files are restored.";
          wantedBy = [ "initrd.target" ];
          requires = [ deviceDependency ];
          after = [
            "systemd-cryptsetup@${luksDeviceName}.service"
            deviceDependency
          ];
          before = [ "sysroot.mount" ];
          unitConfig.DefaultDependencies = "no";
          serviceConfig.Type = "oneshot";
          scriptArgs = "${device} ${snapshotsSubvolumeName} ${subvolumeNameMountPointPairs} ${pathsToKeep} ${toString config.impermanence.keepOldRoots}";
          script = ''
                          #!/bin/bash

            set -euo pipefail

            # Global variables
            MOUNT_POINT="/tmp/btrfs-immutable"

            # Enable debug logging (try multiple locations for persistence)
            DEBUG_LOG="/tmp/immutability-debug.log"
            if [[ -w "/var/log" ]]; then
                DEBUG_LOG="/var/log/immutability-debug.log"
            elif [[ -w "/run" ]]; then
                DEBUG_LOG="/run/immutability-debug.log"
            fi
            exec > >(tee -a "$DEBUG_LOG") 2>&1
            echo "=== IMMUTABILITY SERVICE DEBUG LOG - $(date) ==="
            echo "Script started with arguments: $*"

            # Logger functions
            log() {
                echo "[$(date '+%H:%M:%S')] $*"
            }

            warning() {
                log "WRN $*" >&2
            }

            error() {
                log "ERR $*" >&2
            }

            debug() {
                log "DBG $*"
            }

            abort() {
                error "$1"
                error "Unmounting and quitting"
                error "Debug log saved to $DEBUG_LOG"
                cleanup
                exit 1
            }

            cleanup() {
                if mountpoint -q "$MOUNT_POINT" 2>/dev/null; then
                    umount -R "$MOUNT_POINT" 2>/dev/null || true
                    rm -rf "$MOUNT_POINT"
                fi
            }

            require_test() {
                local condition="$1"
                local path="$2"
                
                debug "Checking requirement: $condition $path"
                case "$condition" in
                    "-d")
                        if [[ ! -d "$path" ]]; then
                            error "Directory check failed for: $path"
                            ls -la "$(dirname "$path")" || true
                            abort "Required directory does not exist: $path"
                        fi
                        debug "Directory check passed: $path"
                        ;;
                    "-b")
                        if [[ ! -b "$path" ]]; then
                            error "Block device check failed for: $path"
                            ls -la "$path" || true
                            file "$path" || true
                            abort "Required block device does not exist: $path"
                        fi
                        debug "Block device check passed: $path"
                        ;;
                    *)
                        error "Unknown condition: $condition"
                        abort "Invalid condition in require_test: $condition"
                        ;;
                esac
            }

            btrfs_sync() {
                local path="$1"
                btrfs filesystem sync "$path"
            }

            btrfs_subvolume_delete() {
                local path="$1"
                if [[ -e "$path" ]]; then
                    debug "Attempting to delete subvolume: $path"
                    if ! btrfs subvolume delete "$path" --commit-after 2>/dev/null; then
                        warning "Failed to delete subvolume $path - may have nested subvolumes"
                        # Try to list what's preventing deletion
                        debug "Contents of $path:"
                        ls -la "$path" 2>/dev/null || true
                        debug "Child subvolumes of $path:"
                        btrfs subvolume list -o "$path" 2>/dev/null || true
                        return 1
                    fi
                    debug "Successfully deleted subvolume: $path"
                fi
            }

            btrfs_subvolume_delete_recursively() {
                local path="$1"
                if [[ ! -e "$path" ]]; then
                    return 0
                fi
                
                # Skip snapshot-related paths to avoid deleting snapshots themselves
                local basename_path=$(basename "$path")
                if [[ "$basename_path" == "@snapshots" || "$basename_path" == ".snapshots" ]]; then
                    debug "Skipping snapshot directory: $path"
                    return 0
                fi
                
                # Check if this is actually a subvolume
                if ! btrfs subvolume show "$path" >/dev/null 2>&1; then
                    warning "$path is not a subvolume, skipping"
                    return 0
                fi
                
                debug "Processing subvolume for deletion: $path"
                
                # First, clean out all non-subvolume contents
                if [[ -d "$path" ]]; then
                    debug "Cleaning non-subvolume contents from: $path"
                    find "$path" -mindepth 1 -maxdepth 1 | while read -r item; do
                        if [[ -e "$item" ]]; then
                            # Check if this item is a btrfs subvolume
                            if btrfs subvolume show "$item" >/dev/null 2>&1; then
                                debug "Found child subvolume, skipping: $item"
                                # Skip child subvolumes - they will prevent parent deletion
                                continue
                            else
                                debug "Removing non-subvolume item: $item"
                                rm -rf "$item" 2>/dev/null || warning "Failed to remove $item"
                            fi
                        fi
                    done
                fi
                
                # Get list of child subvolumes that need to be deleted first
                local output
                debug "Checking for child subvolumes of: $path"
                if output=$(btrfs subvolume list -o "$path" 2>/dev/null); then
                    debug "Found child subvolumes, deleting them first"
                    while IFS= read -r line; do
                        if [[ -n "$line" ]]; then
                            # Parse the subvolume path from the output
                            local subvol_path
                            subvol_path=$(echo "$line" | awk '{for(i=9;i<=NF;i++) printf "%s%s", $i, (i<NF?" ":"");}')
                            if [[ -n "$subvol_path" ]]; then
                                # Skip snapshot-related child subvolumes (but allow FRESH subdirectories)
                                local subvol_basename=$(basename "$subvol_path")
                                if [[ "$subvol_basename" == "@snapshots" || "$subvol_basename" == ".snapshots" ]]; then
                                    debug "Skipping snapshot child subvolume: $subvol_path"
                                    continue
                                fi
                                
                                # The subvol_path is relative to filesystem root
                                local full_path="$MOUNT_POINT/$subvol_path"
                                debug "Recursively deleting child subvolume: $full_path"
                                btrfs_subvolume_delete_recursively "$full_path"
                            fi
                        fi
                    done <<< "$output"
                fi

                # Now try to delete the parent subvolume (should be empty now)
                debug "Attempting to delete now-empty subvolume: $path"
                if ! btrfs_subvolume_delete "$path"; then
                    warning "Failed to delete $path, checking what's left"
                    ls -la "$path" 2>/dev/null || true
                    btrfs subvolume list -o "$path" 2>/dev/null || true
                fi
            }

            btrfs_subvolume_rw() {
                local path="$1"
                btrfs property set -ts "$path" ro false
            }

            snapshot_and_prune_old_roots() {
                local subvolume="$1"
                local subvolume_name="$2"
                local keep_count="$3"

                if [[ "$keep_count" -eq 0 ]]; then
                    debug "Old root snapshots disabled (keep_count=0)"
                    return 0
                fi

                local old_roots_dir="$MOUNT_POINT/@old_roots/$subvolume_name"
                mkdir -p "$old_roots_dir"

                local timestamp
                timestamp=$(date '+%Y-%m-%d_%H-%M-%S')
                local snap_path="$old_roots_dir/$timestamp"
                local suffix=1
                while [[ -e "$snap_path" ]]; do
                    snap_path="$old_roots_dir/''${timestamp}_''${suffix}"
                    suffix=$((suffix + 1))
                done

                log "Creating read-only pre-reset snapshot: $snap_path"
                if ! btrfs subvolume snapshot -r "$subvolume" "$snap_path"; then
                    warning "Failed to create pre-reset snapshot $snap_path; continuing without snapshot"
                    return 0
                fi

                # Prune oldest snapshots beyond keep_count, ordered by Btrfs subvolume ID
                # (strictly monotonic and immune to dual-boot RTC clock jumps).
                local subvol_list
                if subvol_list=$(btrfs subvolume list "$MOUNT_POINT" 2>/dev/null); then
                    local -a old_snaps=()
                    while IFS= read -r snap_rel; do
                        [[ -z "$snap_rel" ]] && continue
                        old_snaps+=("$snap_rel")
                    done < <(
                        echo "$subvol_list" \
                            | awk -v prefix="@old_roots/''${subvolume_name}/" '
                                {
                                    path = ""
                                    for (i = 9; i <= NF; i++) path = path (i > 9 ? " " : "") $i
                                    if (index(path, prefix) == 1) print $2 "\t" path
                                }' \
                            | sort -n \
                            | cut -f2-
                    )

                    local total="''${#old_snaps[@]}"
                    if [[ "$total" -gt "$keep_count" ]]; then
                        local to_delete=$((total - keep_count))
                        log "Pruning $to_delete old root snapshot(s) (keeping newest $keep_count)"
                        for ((i = 0; i < to_delete; i++)); do
                            local victim="$MOUNT_POINT/''${old_snaps[$i]}"
                            debug "Deleting old root snapshot: $victim"
                            btrfs subvolume delete "$victim" --commit-after 2>/dev/null \
                                || warning "Failed to delete old root snapshot: $victim"
                        done
                    fi
                fi
            }

            ensure_parent_dirs() {
                local src_root="$1"
                local dest_root="$2"
                local rel_path="$3"

                local current_path="$dest_root"
                local remaining_path="$rel_path"

                while [[ "$remaining_path" == */* ]]; do
                    local next_part="''${remaining_path%%/*}"
                    current_path="$current_path/$next_part"
                    remaining_path="''${remaining_path#*/}"

                    if [[ ! -d "$current_path" ]]; then
                        mkdir "$current_path"
                        local src_parent="$src_root/''${current_path#$dest_root/}"
                        if [[ -d "$src_parent" ]]; then
                            local src_uid src_gid src_mode
                            src_uid=$(stat -c %u "$src_parent")
                            src_gid=$(stat -c %g "$src_parent")
                            src_mode=$(stat -c %a "$src_parent")
                            chown "$src_uid:$src_gid" "$current_path"
                            chmod "$src_mode" "$current_path"
                        fi
                    fi
                done
            }

            path_belongs_to_subvolume() {
                local subvolume_mount_point="$1"
                local path_to_keep="$2"

                if [[ "$subvolume_mount_point" == "/" ]]; then
                    [[ "$path_to_keep" != "/home/"* ]]
                else
                    [[ "$path_to_keep" == "$subvolume_mount_point/"* ]]
                fi
            }

            stage_persistent_files() {
                local subvolume_mount_point="$1"
                local paths_to_keep="$2"
                local source_subvolume="$3"
                local staging_dir="$4"

                mkdir -p "$staging_dir"
                debug "Staging persistent paths in same-subvolume directory: $staging_dir"

                local -a paths_array
                IFS=' ' read -ra paths_array <<< "$paths_to_keep"

                for path_to_keep in "''${paths_array[@]}"; do
                    if ! path_belongs_to_subvolume "$subvolume_mount_point" "$path_to_keep"; then
                        continue
                    fi

                    local rel_path="''${path_to_keep#$subvolume_mount_point}"
                    rel_path="''${rel_path#/}"
                    local source_path="$source_subvolume/$rel_path"
                    local target_path="$staging_dir/$rel_path"

                    if [[ -e "$target_path" || -L "$target_path" ]]; then
                        debug "Already staged (parent moved or prior interrupted run): $rel_path"
                        continue
                    fi

                    if [[ -e "$source_path" || -L "$source_path" ]]; then
                        ensure_parent_dirs "$source_subvolume" "$staging_dir" "$rel_path"
                        if mv "$source_path" "$target_path"; then
                            debug "Staged path: $source_path -> $target_path"
                        else
                            warning "Failed to stage path: $source_path -> $target_path"
                        fi
                    else
                        debug "Persistent path not present yet: $source_path"
                    fi
                done
            }

            clear_subvolume_contents() {
                local subvolume="$1"
                local subvolume_name="$2"
                local staging_basename="$3"

                debug "Clearing contents of subvolume: $subvolume"

                if [[ ! -d "$subvolume" ]]; then
                    warning "Subvolume directory does not exist: $subvolume"
                    return 1
                fi

                # Critical top-level directories/subvolumes to always preserve
                local -a critical_paths=(
                    "nix"
                    ".snapshots"
                    "@snapshots"
                    "boot"
                    "$staging_basename"
                )

                debug "Critical paths to preserve: ''${critical_paths[*]}"

                # Delete all non-critical nested subvolumes inside $subvolume (deepest-first),
                # including systemd-created @/var/tmp, @/var/lib/portables, @/var/lib/machines,
                # @/srv, and any stray subvolumes such as @/home/.snapshots.
                local subvol_list
                if subvol_list=$(btrfs subvolume list -o "$subvolume" 2>/dev/null); then
                    while IFS= read -r subvol_path; do
                        [[ -z "$subvol_path" ]] && continue
                        if [[ "$subvol_path" != "$subvolume_name/"* ]]; then
                            continue
                        fi

                        local rel_subvol="''${subvol_path#$subvolume_name/}"
                        local top_component="''${rel_subvol%%/*}"
                        local is_critical=false
                        for critical_path in "''${critical_paths[@]}"; do
                            if [[ "$top_component" == "$critical_path" ]]; then
                                is_critical=true
                                break
                            fi
                        done

                        if [[ "$is_critical" == true ]]; then
                            debug "Preserving nested subvolume under critical path: $subvol_path"
                            continue
                        fi

                        local full_subvol_path="$MOUNT_POINT/$subvol_path"
                        debug "Deleting nested subvolume: $full_subvol_path"
                        if ! btrfs subvolume delete "$full_subvol_path" --commit-after 2>/dev/null; then
                            warning "Direct delete failed for nested subvolume $full_subvol_path, trying recursive deletion"
                            btrfs_subvolume_delete_recursively "$full_subvol_path"
                        fi
                    done < <(echo "$subvol_list" | awk '{for(i=9;i<=NF;i++) printf "%s%s", $i, (i<NF?" ":""); print ""}' | sort -r)
                fi

                # Remove all remaining top-level contents except critical paths
                find "$subvolume" -mindepth 1 -maxdepth 1 | while read -r item; do
                    local basename_item=$(basename "$item")
                    local should_preserve=false

                    for critical_path in "''${critical_paths[@]}"; do
                        if [[ "$basename_item" == "$critical_path" ]]; then
                            should_preserve=true
                            break
                        fi
                    done

                    if [[ "$should_preserve" == true ]]; then
                        debug "Preserving critical path: $item"
                    elif [[ -d "$item" ]] && btrfs subvolume show "$item" >/dev/null 2>&1; then
                        debug "Deleting non-critical subvolume: $item"
                        if ! btrfs subvolume delete "$item" --commit-after 2>/dev/null; then
                            warning "Failed to delete subvolume $item, trying recursive deletion"
                            btrfs_subvolume_delete_recursively "$item"
                        fi
                    else
                        debug "Removing non-critical item: $item"
                        if [[ -d "$item" ]]; then
                            rm -rf "$item" 2>/dev/null || warning "Failed to remove directory: $item"
                        else
                            rm -f "$item" 2>/dev/null || warning "Failed to remove file: $item"
                        fi
                    fi
                done

                debug "Subvolume contents cleared successfully"
            }

            restore_persistent_files() {
                local subvolume_mount_point="$1"
                local paths_to_keep="$2"
                local staging_dir="$3"
                local target_subvolume="$4"

                debug "Restoring staged persistent paths to: $target_subvolume"

                local -a paths_array
                IFS=' ' read -ra paths_array <<< "$paths_to_keep"

                for path_to_keep in "''${paths_array[@]}"; do
                    if ! path_belongs_to_subvolume "$subvolume_mount_point" "$path_to_keep"; then
                        continue
                    fi

                    local rel_path="''${path_to_keep#$subvolume_mount_point}"
                    rel_path="''${rel_path#/}"
                    local staged_path="$staging_dir/$rel_path"
                    local dest_path="$target_subvolume/$rel_path"

                    if [[ -e "$dest_path" || -L "$dest_path" ]]; then
                        debug "Already restored: $rel_path"
                        continue
                    fi

                    if [[ -e "$staged_path" || -L "$staged_path" ]]; then
                        ensure_parent_dirs "$staging_dir" "$target_subvolume" "$rel_path"
                        if mv "$staged_path" "$dest_path"; then
                            debug "Restored path: $staged_path -> $dest_path"
                        else
                            error "Failed to restore path: $staged_path -> $dest_path"
                            return 1
                        fi
                    fi
                done

                # Only remove the staging skeleton if no unexpected files remain inside
                if [[ -n "$(find "$staging_dir" -mindepth 1 ! -type d -print -quit 2>/dev/null)" ]]; then
                    warning "Unexpected files still remain in $staging_dir; leaving staging directory intact"
                else
                    rm -rf "$staging_dir"
                fi

                log "Successfully restored persistent files"
            }

            mount_subvolumes() {
                local disk="$1"
                local mount_point="$2"
                local snapshots_subvolume="$3"
                shift 3
                local subvolume_names=("$@")
                
                require_test "-b" "$disk"
                mkdir -p "$mount_point"
                
                if ! mount -t btrfs -o "subvolid=5,user_subvol_rm_allowed" "$disk" "$mount_point" 2>&1; then
                    error "Failed to mount root subvolume"
                    abort "Cannot mount BTRFS root subvolume"
                fi
                debug "Root subvolume mounted successfully"
                
                btrfs subvolume list "$mount_point" || warning "Could not list subvolumes"
                
                # Mount all subvolumes including snapshots
                local all_subvolumes=("''${subvolume_names[@]}" "$snapshots_subvolume")
                debug "All subvolumes to mount: ''${all_subvolumes[*]}"
                
                for subvolume_name in "''${all_subvolumes[@]}"; do
                    local subvol_mount="$mount_point/$subvolume_name"
                    debug "Mounting subvolume $subvolume_name to $subvol_mount"
                    mkdir -p "$subvol_mount"
                    
                    # Check if subvolume exists before trying to mount
                    if btrfs subvolume show "$mount_point/$subvolume_name" >/dev/null 2>&1; then
                        debug "Subvolume $subvolume_name exists, mounting..."
                        if ! mount -t btrfs -o "subvol=$subvolume_name,user_subvol_rm_allowed" "$disk" "$subvol_mount" 2>/dev/null; then
                            warning "Failed to mount subvolume $subvolume_name, continuing..."
                        else
                            debug "Successfully mounted $subvolume_name"
                        fi
                    else
                        warning "Subvolume $subvolume_name does not exist, skipping mount"
                    fi
                done
                
                debug "Mount operations completed"
            }

            unmount_subvolumes() {
                local mount_point="$1"
                umount -R "$mount_point" 2>/dev/null || true
                rm -rf "$mount_point"
            }

            main() {
                debug "Main function called with $# arguments"
                
                if [[ $# -ne 5 ]]; then
                    error "Invalid number of arguments: $#"
                    error "Arguments received: $*"
                    abort "Usage: $0 <disk> <snapshots_subvolume> <subvol_pairs> <paths_to_keep> <keep_old_roots>"
                fi
                
                local disk="$1"
                local snapshots_subvolume_name="$2"
                local subvolume_pairs_str="$3"
                local paths_to_keep_str="$4"
                local keep_old_roots="$5"
                
                debug "Disk: $disk"
                debug "Snapshots subvolume: $snapshots_subvolume_name"
                debug "Subvolume pairs string: $subvolume_pairs_str"
                debug "Paths to keep string: $paths_to_keep_str"
                debug "Keep old roots: $keep_old_roots"
                
                # Convert space-separated strings to arrays
                local -a subvolume_pairs subvolume_names
                IFS=' ' read -ra subvolume_pairs <<< "$subvolume_pairs_str"
                debug "Parsed subvolume pairs: ''${subvolume_pairs[*]}"
                
                # Extract subvolume names from pairs
                for pair in "''${subvolume_pairs[@]}"; do
                    subvolume_names+=("''${pair%%=*}")
                done
                debug "Extracted subvolume names: ''${subvolume_names[*]}"
                
                # Sort paths to keep
                local paths_to_keep
                paths_to_keep=$(echo "$paths_to_keep_str" | tr ' ' '\n' | sort | tr '\n' ' ')
                paths_to_keep="''${paths_to_keep% }"  # Remove trailing space
                debug "Sorted paths to keep: $paths_to_keep"
                
                log "Starting impermanence reset for: ''${subvolume_names[*]}"
                log "Preserving paths: $paths_to_keep"
                
                # Set up cleanup trap
                trap cleanup EXIT ERR
                
                mount_subvolumes "$disk" "$MOUNT_POINT" "$snapshots_subvolume_name" "''${subvolume_names[@]}"
                
                for pair in "''${subvolume_pairs[@]}"; do
                    local subvolume_name="''${pair%%=*}"
                    local subvolume_mount_point="''${pair#*=}"
                    log "Processing subvolume: $subvolume_name"

                    local subvolume="$MOUNT_POINT/$subvolume_name"
                    local staging_basename=".impermanence-preserve"
                    local staging_dir="$subvolume/$staging_basename"

                    # Clean up any leftover FRESH subvolume from older versions of this script
                    local legacy_fresh="$MOUNT_POINT/$snapshots_subvolume_name/$subvolume_name/FRESH"
                    if [[ -e "$legacy_fresh" ]]; then
                        btrfs_subvolume_delete_recursively "$legacy_fresh"
                    fi

                    # Snapshot the full pre-reset subvolume into @old_roots/<subvol>/<timestamp>
                    # before modifying anything, and prune beyond keep_old_roots.
                    snapshot_and_prune_old_roots "$subvolume" "$subvolume_name" "$keep_old_roots"

                    # Move persistent paths into a same-subvolume staging directory (O(1) rename)
                    log "Staging persistent paths within $subvolume_name"
                    stage_persistent_files "$subvolume_mount_point" "$paths_to_keep" "$subvolume" "$staging_dir"

                    # Clear non-critical contents and nested subvolumes (preserving staging_dir)
                    log "Clearing contents of subvolume while preserving structure"
                    clear_subvolume_contents "$subvolume" "$subvolume_name" "$staging_basename"

                    # Move persistent paths back into place (O(1) rename)
                    log "Restoring persistent paths to cleared subvolume"
                    restore_persistent_files "$subvolume_mount_point" "$paths_to_keep" "$staging_dir" "$subvolume"

                    log "Completed processing $subvolume_name"
                done
                
                unmount_subvolumes "$MOUNT_POINT"
                
                log "Btrfs impermanence reset completed successfully"
                echo "=== IMMUTABILITY SERVICE COMPLETED SUCCESSFULLY - $(date) ==="
            }

            # Run main function with all arguments
            main "$@" 

          '';
        };
      };
    };
  };
}
