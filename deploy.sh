#!/bin/bash

# Main config
DIR=$(cd "$(dirname "$0")" && pwd)
PLUGINSLUG=$(basename "$DIR")
MAINFILE="$PLUGINSLUG.php"
# SVN user
SVNUSER=""
# Verbose mode
VERBOSE=false
# Deploy mode
DEPLOY=false
# Skip assets
SKIP_ASSETS=false
# Script name
SCRIPT_NAME=$(basename "$0")
# Git branch
GITBRANCH="main"
# Files included in both WordPress.org and GitHub downloads.
RSYNC_FILTERS=(
    --prune-empty-dirs
    --exclude=".*" --exclude="*.sh" --exclude="AGENTS.md"
    --exclude="tests" --exclude="test" --exclude="node_modules"
    --exclude="docs" --exclude="examples" --exclude="plans"
    --exclude="coverage" --exclude="build" --exclude="dist"
    --include="*/"
    --include="/wp-weixin.php" --include="/functions.php"
    --include="/uninstall.php" --include="/readme.txt" --include="/LICENSE"
    --include="/inc/**.php" --include="/css/**.css" --include="/js/**.js"
    --include="/images/**.png" --include="/images/**.jpg"
    --include="/images/**.jpeg" --include="/images/**.gif"
    --include="/images/**.svg" --include="/images/**.webp" --include="/images/**.ico"
    --include="/languages/**.po" --include="/languages/**.mo" --include="/languages/**.pot"
    --include="/lib/phpqrcode/phpqrcode.php" --include="/lib/phpqrcode/LICENSE"
    --include="/lib/phpqrcode/README" --include="/lib/phpqrcode/VERSION"
    --include="/lib/wechat-sdk/wechat-sdk.php"
    --exclude="*"
)

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--deploy)
            DEPLOY=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -sa|--skip-assets)
            SKIP_ASSETS=true
            shift
            ;;
        -b|--branch)
            if [[ -z "$2" || "$2" == -* ]]; then
                echo "Error: Missing value for --branch option."
                exit 1
            fi
            GITBRANCH="$2"
            shift 2
            ;;
        -mf|--mainfile)
            if [[ -z "$2" || "$2" == -* ]]; then
                echo "Error: Missing value for --mainfile option."
                exit 1
            fi
            MAINFILE="$2"
            shift 2
            ;;
        -p|--path)
            if [[ -z "$2" || "$2" == -* ]]; then
                echo "Error: Missing value for --path option."
                exit 1
            fi
            DIR="$2"
            shift 2
            ;;
        -s|--slug)
            if [[ -z "$2" || "$2" == -* ]]; then
                echo "Error: Missing value for --slug option."
                exit 1
            fi
            PLUGINSLUG="$2"
            shift 2
            ;;
        -h|--help)
            echo "Deploy WordPress plugin to the official repository."
            echo "Dry-run mode is enabled by default. Use -d or --deploy to deploy."
            echo "Usage: ./$SCRIPT_NAME <svn-user> [-d|--deploy] [-v|--verbose] [-sa|--skip-assets] [-b|--branch <branch>] [-mf|--mainfile <mainfile.php>] [-p|--path <plugin-path>] [-s|--slug <plugin-slug>]"
            exit 0
            ;;
        *)
            # Assume the first non-flag argument is SVNUSER
            if [[ -z "$SVNUSER" ]]; then
                SVNUSER="$1"
                shift
            else
                echo "Error: Unexpected argument '$1'."
                exit 1
            fi
            ;;
    esac
done

# Validate required parameter
if [[ -z "$SVNUSER" ]]; then
    echo "Error: Missing required parameter <svn-user>."
    echo "Usage: ./$SCRIPT_NAME <svn-user> [-d|--deploy] [-v|--verbose] [-sa|--skip-assets] [-b|--branch <branch>] [-mf|--mainfile <mainfile.php>] [-p|--path <plugin-path>] [-s|--slug <plugin-slug>]"
    exit 1
fi

# Debug output (optional, for testing purposes)
if [[ "$VERBOSE" == true ]]; then
    echo "SVNUSER: $SVNUSER"
    echo "DEPLOY: $DEPLOY"
    echo "VERBOSE: $VERBOSE"
    echo "SKIP_ASSETS: $SKIP_ASSETS"
    echo "GITBRANCH: $GITBRANCH"
    echo "MAINFILE: $MAINFILE"
    echo "DIR: $DIR"
    echo "PLUGINSLUG: $PLUGINSLUG"
fi

# Git config
GITPATH="$DIR/"
# SVN config
SVNPATH="/tmp/$PLUGINSLUG" # path to a temp SVN repo. No trailing slash required and don't add trunk.
SVNURL="https://plugins.svn.wordpress.org/$PLUGINSLUG/" # Remote SVN repo on wordpress.org, with no trailing slash

cd "$GITPATH" || exit 1

# Function to handle command errors
handle_error() {
    local cmd="$1"
    local exit_code="$2"
    echo "Error: $cmd command failed with exit code $exit_code"
    cd "$GITPATH" || {
        echo "Error: Unable to change directory to $GITPATH"
        exit 1
    }
    git checkout "$CURRENTBRANCH"
    exit 1
}

# Function to execute or echo commands based on deploy mode
execute_or_echo() {
    local command="$1"
    shift
    local args=("$@")

    # Determine the command type (e.g., git, svn)
    case "$command" in
        git)
            # In dry-run mode, allow all git commands except commit, tag, push
            if ! $DEPLOY && [[ "${args[0]}" == "commit" || "${args[0]}" == "tag" || "${args[0]}" == "push" ]]; then
                echo "[DRY-RUN] $command ${args[*]}"
            else
                if $VERBOSE; then
                    echo "$command ${args[*]}"
                fi
                "$command" "${args[@]}"
                local exit_code=$?
                if [[ $exit_code -ne 0 ]]; then
                    # Make exception for git commit when there's nothing to commit
                    if [[ "$command" == "git" && "${args[0]}" == "commit" && $exit_code -eq 1 ]]; then
                        # Check if the error is about "nothing to commit"
                        if git status | grep -q "nothing to commit"; then
                            echo "Notice: Nothing to commit, continuing with deployment"
                            return 0
                        fi
                    fi
                    handle_error "$command ${args[*]}" "$exit_code"
                fi
            fi
            ;;
        svn)
            # In dry-run mode, allow all svn commands except commit
            if ! $DEPLOY && [[ "${args[0]}" == "commit" ]]; then
                echo "[DRY-RUN] $command ${args[*]}"
            else
                if $VERBOSE; then
                    echo "$command ${args[*]}"
                fi
                "$command" "${args[@]}"
                local exit_code=$?
                if [[ $exit_code -ne 0 ]]; then
                    handle_error "$command ${args[*]}" "$exit_code"
                fi
            fi
            ;;
        gh)
        # In dry-run mode, disallow all gh commands
            if ! $DEPLOY; then
                echo "[DRY-RUN] gh ${args[*]}"
            else
                if $VERBOSE; then
                    echo "gh ${args[*]}"
                fi
                "$command" "${args[@]}"
                local exit_code=$?
                if [[ $exit_code -ne 0 ]]; then
                    handle_error "$command ${args[*]}" "$exit_code"
                fi
            fi
            ;;
        *)
        # For other commands, actually execute them
            if $VERBOSE; then
                echo "$command ${args[*]}"
            fi
            "$command" "${args[@]}"
            local exit_code=$?
            if [[ $exit_code -ne 0 ]]; then
                handle_error "$command ${args[*]}" "$exit_code"
            fi
        ;;
    esac
}

echo ".........................................."
echo ""

if $DEPLOY; then
    echo "Deployment"
else
    echo "Dry-run - use --deploy to deploy"
fi

echo ""
echo ".........................................."
echo ""

# Check if subversion is installed before running
if ! which svn >/dev/null; then
    echo "Command 'svn' not found. Exiting."
    exit 1
fi

# Prompt for commit message
echo -e "Enter a commit message for this new version: \c"
read -r COMMITMSG

# Check that GITBRANCH exists
if ! git show-ref --verify --quiet "refs/heads/$GITBRANCH"; then
    echo "Branch $GITBRANCH does not exist. Exiting."
    exit 1
fi

# If gh cli is installed, check if user is authenticated
if which gh > /dev/null; then
    # If the user is not authenticated, instruct to run 'gh auth login' and exit
    if ! gh auth status > /dev/null 2>&1; then
        echo "You are not authenticated. Please run 'gh auth login'. Exiting."
        exit 1
    fi
fi

# Keep the current branch so that we can switch back to it later
CURRENTBRANCH=$(git rev-parse --abbrev-ref HEAD)

# Switch to $GITBRANCH branch
execute_or_echo git checkout "$GITBRANCH"

# Check version in readme.txt is the same as plugin file
NEWVERSION1=$(grep "^Stable tag:" "$GITPATH"/readme.txt | awk -F' ' '{print $NF}')
NEWVERSION2=$(grep -E "^[[:space:]]*\*?[[:space:]]*Version:" "$GITPATH"/"$MAINFILE" | awk -F' ' '{print $NF}')
echo "readme.txt version: $NEWVERSION1"
echo "$MAINFILE version: $NEWVERSION2"

# Check if version in readme.txt & $MAINFILE don't match
if [ "$NEWVERSION1" != "$NEWVERSION2" ]; then
    echo "Version in readme.txt & $MAINFILE don't match. Exiting."
    exit 1
fi

# Check if git tag exists
if git show-ref --tags --quiet --verify -- "refs/tags/$NEWVERSION1" || git show-ref --tags --quiet --verify -- "refs/tags/v$NEWVERSION1"; then
    echo "Version $NEWVERSION1 already exists as git tag. Exiting."
    exit 1
fi

# Check the WordPress.org version before pushing Git or creating a GitHub release.
SVNTAGS=$(svn list "${SVNURL%/}/tags/")
SVNSTATUS=$?
if [[ $SVNSTATUS -ne 0 ]]; then
    handle_error "svn list ${SVNURL%/}/tags/" "$SVNSTATUS"
fi
if grep -Fxq "$NEWVERSION1/" <<< "$SVNTAGS"; then
    echo "Tag $NEWVERSION1 already exists. Exiting."
    execute_or_echo git checkout "$CURRENTBRANCH"
    exit 1
fi

# Commit changes
execute_or_echo git commit -am "$COMMITMSG"

# Push changes to origin
execute_or_echo git push origin "$GITBRANCH"

# check if gh cli is installed
if which gh > /dev/null; then
    # Create a GitHub release using the GitHub API
    echo "Creating GitHub release for $NEWVERSION1..."

    # Define the GitHub repository owner and name
    GITHUB_OWNER=$(git config --get remote.origin.url | sed -E 's#(https://github.com|git@github.com:)([^/]+)/.*#\2#')
    GITHUB_REPO=$(git config --get remote.origin.url | sed -E 's#(https://github.com|git@github.com:)[^/]+/([^/]+).git#\2#')
    # Define the release path
    RELEASEPATH="/tmp/$PLUGINSLUG-release/"
    # Define the zip file name
    ZIPFILE="$PLUGINSLUG.zip"

    # Delete the release path if it doesn't exist
    if [ -d "$RELEASEPATH" ]; then
        execute_or_echo rm -fr "$RELEASEPATH"
    fi

    # Create the release path
    execute_or_echo mkdir -p "$RELEASEPATH"

    # Export tracked files, then keep only the plugin files needed for release.
    execute_or_echo git checkout-index -a -f --prefix="$RELEASEPATH/source/"
    execute_or_echo mkdir -p "$RELEASEPATH/$PLUGINSLUG"
    execute_or_echo rsync -r "${RSYNC_FILTERS[@]}" "$RELEASEPATH/source/" "$RELEASEPATH/$PLUGINSLUG/"
    execute_or_echo rm -fr "$RELEASEPATH/source/"

    # Create the zip file from the prepared release directory.
    execute_or_echo rm -f "/tmp/$ZIPFILE"
    execute_or_echo bash -c 'cd "$1" && zip -qr "$2" "$3"' _ "$RELEASEPATH" "/tmp/$ZIPFILE" "$PLUGINSLUG"

    # Delete the release path
    execute_or_echo rm -fr "$RELEASEPATH"

    # use gh cli to create a release
    execute_or_echo gh release create v"$NEWVERSION1" \
        --target "$(git rev-parse HEAD)" \
        --title "Release v$NEWVERSION1" \
        --notes "Auto-deployed from tag $NEWVERSION1" \
        --repo "$GITHUB_OWNER/$GITHUB_REPO" \
        "/tmp/$ZIPFILE"

    # Delete the zip file
   execute_or_echo rm -f "/tmp/$ZIPFILE"
else
    echo "Command 'gh' not found. Skipping GitHub release creation."
fi

# Delete the local SVN repo if it exists
if [ -d "$SVNPATH" ]; then
    execute_or_echo rm -fr "$SVNPATH"
fi

# Check out the top-level directories without downloading old release tags.
execute_or_echo svn checkout --depth immediates "$SVNURL" "$SVNPATH"

echo "SVN repository checked out to $SVNPATH"

# Keep tags empty locally so the script can add just the new release.
if [ ! -d "$SVNPATH"/tags ]; then
    execute_or_echo svn mkdir "$SVNPATH"/tags
fi

# Download the existing files the script may replace or update.
if [ -d "$SVNPATH"/trunk ]; then
    execute_or_echo svn update --set-depth infinity "$SVNPATH"/trunk
else
    execute_or_echo svn mkdir "$SVNPATH"/trunk
fi

if [ ! -d "$SVNPATH"/assets ]; then
    execute_or_echo svn mkdir "$SVNPATH"/assets
elif ! $SKIP_ASSETS; then
    execute_or_echo svn update --set-depth infinity "$SVNPATH"/assets
fi

# Clear SVN repo trunk only if it is not empty
if [ -n "$(ls -A "$SVNPATH"/trunk/ 2>/dev/null)" ]; then
    shopt -s dotglob nullglob
    execute_or_echo svn rm --force "$SVNPATH"/trunk/*
    shopt -u dotglob nullglob
else
    echo "Trunk is already empty. Skipping removal."
fi

# Export tracked files and apply the same restrictions as the GitHub download.
execute_or_echo git checkout-index -a -f --prefix="$SVNPATH/export/"
execute_or_echo rsync -r "${RSYNC_FILTERS[@]}" "$SVNPATH/export/" "$SVNPATH/trunk/"
execute_or_echo rm -fr "$SVNPATH/export/"

# Ignore files
execute_or_echo svn propset svn:ignore "deploy.sh
.DS_Store
.phpcs
.phpcs.xml.dist
.vscode
.git
.gitignore
tests
AGENTS.md" "$SVNPATH/trunk/"

# Add every prepared file before copying trunk into the release tag.
execute_or_echo cd "$SVNPATH"/trunk/
execute_or_echo svn add --force --no-ignore .

echo "Added plugin files to SVN trunk."

# Create new SVN tag
execute_or_echo cd "$SVNPATH"

execute_or_echo svn copy trunk tags/"$NEWVERSION1"

# The tag already contains every file registered in trunk.
execute_or_echo cd "$SVNPATH"/tags/"$NEWVERSION1"

echo "Added new files to SVN tag $NEWVERSION1."

if ! $SKIP_ASSETS; then
    # Change to the assets folder
    execute_or_echo cd "$SVNPATH"/assets/

    # Pause the script until the user presses a key
    echo "Adjust assets in $SVNPATH/assets/ and press any key to continue..."
    read -rn 1 -s

    # Add new listing images without splitting filenames at spaces.
    execute_or_echo svn add --force .
fi

# Commit trunk, tag and assets changes in one step
execute_or_echo cd "$SVNPATH"

echo "Changed path to $SVNPATH - svn status is:"
# show the svn status
execute_or_echo svn status

# Wait for user comfirmation before committing
read -p "Are you sure you want to commit these changes? (y/n): " -n 1 -r
echo

if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "SVN Commit cancelled."

    # Get back to the git directory
    execute_or_echo cd "$GITPATH"

    # check if gh cli is installed and remove GitHub release
    if which gh > /dev/null; then
        # Get GitHub repository information from git config
        GITHUB_OWNER=$(git config --get remote.origin.url | sed -E 's#(https://github.com|git@github.com:)([^/]+)/.*#\2#')
        GITHUB_REPO=$(git config --get remote.origin.url | sed -E 's#(https://github.com|git@github.com:)[^/]+/([^/]+).git#\2#')

        # Delete the GitHub release
        execute_or_echo gh release delete "v$NEWVERSION1" --repo "$GITHUB_OWNER/$GITHUB_REPO" --yes
        # ! Note that the v$NEWVERSION1 git tag still remains in the repository
        # also delete it from remote
        execute_or_echo git push origin --delete "v$NEWVERSION1"
    fi

    # ASK if the user wants to delete the temporary SVN directory
    read -p "Do you want to delete the temporary SVN directory $SVNPATH? (y/n): " -n 1 -r
    echo

    if [[ $REPLY =~ ^[Yy]$ ]]; then
        # Clean up temporary directory
        execute_or_echo rm -fr "${SVNPATH:?}/"
        echo "Temporary SVN directory $SVNPATH was deleted."
    else
        echo "Temporary SVN directory $SVNPATH was NOT deleted."
    fi

    # Switch back to the original branch
    execute_or_echo git checkout "$CURRENTBRANCH"

    exit 0
fi

execute_or_echo svn commit --username="$SVNUSER" -m "$COMMITMSG"

# Go back to current directory
execute_or_echo cd "$GITPATH"

if [[ $REPLY =~ ^[Yy]$ ]]; then
    # Clean up temporary directory
    execute_or_echo rm -fr "${SVNPATH:?}/"
    echo "Temporary SVN directory $SVNPATH was deleted."
else
    echo "Temporary SVN directory $SVNPATH was NOT deleted."
fi

# Switch back to the original branch
execute_or_echo git checkout "$CURRENTBRANCH"

if ! $DEPLOY; then
    echo "*** Dry-run complete. No commits, pushes or releases were published. Local preparation files were changed. ***"
else
    echo "*** Deployment complete. ***"
fi

echo ""
