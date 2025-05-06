#!/bin/bash

# GitHub Operations Helper Script
# A utility script to simplify common Git operations

# Text colors for better readability
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Repository information
REPO_NAME=$(basename $(git rev-parse --show-toplevel 2>/dev/null) 2>/dev/null)
CURRENT_BRANCH=$(git branch --show-current 2>/dev/null)

# Display header
show_header() {
    clear
    echo -e "${BLUE}============================================${NC}"
    echo -e "${BLUE}          GitHub Operations Helper          ${NC}"
    echo -e "${BLUE}============================================${NC}"
    
    if [ -n "$REPO_NAME" ]; then
        echo -e "${GREEN}Repository:${NC} $REPO_NAME"
        echo -e "${GREEN}Current Branch:${NC} $CURRENT_BRANCH"
        echo ""
    else
        echo -e "${YELLOW}Not in a Git repository${NC}"
        echo ""
    fi
}

# Check if we're in a Git repository
check_git_repo() {
    if ! git rev-parse --is-inside-work-tree &>/dev/null; then
        echo -e "${RED}Error: Not in a Git repository${NC}"
        return 1
    fi
    return 0
}

# Push changes to GitHub
git_push() {
    check_git_repo || return
    
    echo -e "${BLUE}Pushing to GitHub...${NC}"
    
    # Check if there are uncommitted changes
    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${YELLOW}You have uncommitted changes.${NC}"
        read -p "Would you like to commit them first? (y/n): " commit_first
        if [[ $commit_first =~ ^[Yy]$ ]]; then
            git_commit
        else
            echo -e "${YELLOW}Pushing only previously committed changes.${NC}"
        fi
    fi
    
    # Push to remote
    git push origin $CURRENT_BRANCH
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Successfully pushed to GitHub!${NC}"
    else
        echo -e "${RED}Push failed. Please check the error message above.${NC}"
    fi
}

# Pull changes from GitHub
git_pull() {
    check_git_repo || return
    
    echo -e "${BLUE}Pulling from GitHub...${NC}"
    
    # Check if there are uncommitted changes
    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${YELLOW}Warning: You have uncommitted changes.${NC}"
        read -p "Would you like to stash them first? (y/n): " stash_first
        if [[ $stash_first =~ ^[Yy]$ ]]; then
            git stash
            echo -e "${GREEN}Changes stashed.${NC}"
        else
            echo -e "${YELLOW}Attempting to pull without stashing. This might fail if there are conflicts.${NC}"
        fi
    fi
    
    # Pull from remote
    git pull origin $CURRENT_BRANCH
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Successfully pulled from GitHub!${NC}"
        # Pop stashed changes if we stashed them
        if [[ -n $stash_first && $stash_first =~ ^[Yy]$ ]]; then
            git stash pop
            echo -e "${GREEN}Stashed changes reapplied.${NC}"
        fi
    else
        echo -e "${RED}Pull failed. Please check the error message above.${NC}"
    fi
}

# Commit changes
git_commit() {
    check_git_repo || return
    
    echo -e "${BLUE}Committing changes...${NC}"
    
    # Check if there are changes to commit
    if [ -z "$(git status --porcelain)" ]; then
        echo -e "${YELLOW}No changes to commit.${NC}"
        return
    fi
    
    # Show status
    echo -e "${BLUE}Current status:${NC}"
    git status -s
    echo ""
    
    # Ask what to add
    echo -e "${BLUE}What would you like to commit?${NC}"
    echo "1) All changes"
    echo "2) Specific files"
    read -p "Select option (1/2): " add_option
    
    if [ "$add_option" == "1" ]; then
        git add -A
    elif [ "$add_option" == "2" ]; then
        read -p "Enter file patterns to add (space-separated): " files_to_add
        git add $files_to_add
    else
        echo -e "${RED}Invalid option.${NC}"
        return
    fi
    
    # Enter commit message
    read -p "Enter commit message: " commit_message
    
    if [ -z "$commit_message" ]; then
        echo -e "${RED}Commit message cannot be empty.${NC}"
        return
    fi
    
    # Commit
    git commit -m "$commit_message"
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Successfully committed changes!${NC}"
    else
        echo -e "${RED}Commit failed. Please check the error message above.${NC}"
    fi
}

# Check repository status
git_status() {
    check_git_repo || return
    
    echo -e "${BLUE}Current repository status:${NC}"
    git status
    
    echo ""
    read -p "Press Enter to continue..."
}

# View commit log
git_log() {
    check_git_repo || return
    
    echo -e "${BLUE}Recent commits:${NC}"
    git log --oneline -n 10
    
    echo ""
    read -p "Press Enter to continue..."
}

# Create a new branch
git_new_branch() {
    check_git_repo || return
    
    read -p "Enter new branch name: " branch_name
    
    if [ -z "$branch_name" ]; then
        echo -e "${RED}Branch name cannot be empty.${NC}"
        return
    fi
    
    # Create and switch to new branch
    git checkout -b $branch_name
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Created and switched to branch '$branch_name'.${NC}"
        CURRENT_BRANCH=$branch_name
    else
        echo -e "${RED}Failed to create branch. Please check the error message above.${NC}"
    fi
}

# Switch branches
git_switch_branch() {
    check_git_repo || return
    
    # Get list of branches
    echo -e "${BLUE}Available branches:${NC}"
    git branch
    
    read -p "Enter branch name to switch to: " branch_name
    
    if [ -z "$branch_name" ]; then
        echo -e "${RED}Branch name cannot be empty.${NC}"
        return
    fi
    
    # Check if there are uncommitted changes
    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${YELLOW}Warning: You have uncommitted changes.${NC}"
        read -p "Would you like to stash them first? (y/n): " stash_first
        if [[ $stash_first =~ ^[Yy]$ ]]; then
            git stash
            echo -e "${GREEN}Changes stashed.${NC}"
        else
            echo -e "${YELLOW}Attempting to switch without stashing. This might fail if there are conflicts.${NC}"
        fi
    fi
    
    # Switch branch
    git checkout $branch_name
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Switched to branch '$branch_name'.${NC}"
        CURRENT_BRANCH=$branch_name
        
        # Pop stashed changes if we stashed them
        if [[ -n $stash_first && $stash_first =~ ^[Yy]$ ]]; then
            git stash pop
            echo -e "${GREEN}Stashed changes reapplied.${NC}"
        fi
    else
        echo -e "${RED}Failed to switch branch. Please check the error message above.${NC}"
    fi
}

# Clone a repository
git_clone() {
    read -p "Enter repository URL to clone: " repo_url
    
    if [ -z "$repo_url" ]; then
        echo -e "${RED}Repository URL cannot be empty.${NC}"
        return
    fi
    
    read -p "Enter directory name (leave empty for default): " dir_name
    
    if [ -z "$dir_name" ]; then
        git clone $repo_url
    else
        git clone $repo_url $dir_name
    fi
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Repository cloned successfully!${NC}"
        
        # Ask if user wants to cd into the cloned directory
        if [ -z "$dir_name" ]; then
            dir_name=$(basename $repo_url .git)
        fi
        
        read -p "Would you like to change to the cloned directory? (y/n): " change_dir
        if [[ $change_dir =~ ^[Yy]$ ]]; then
            cd $dir_name
            REPO_NAME=$dir_name
            CURRENT_BRANCH=$(git branch --show-current)
        fi
    else
        echo -e "${RED}Clone failed. Please check the error message above.${NC}"
    fi
}

# Show what would be pushed
git_dry_run_push() {
    check_git_repo || return
    
    echo -e "${BLUE}Showing what would be pushed (dry run):${NC}"
    git push --dry-run origin $CURRENT_BRANCH -v
    
    echo ""
    read -p "Press Enter to continue..."
}

# Main menu
show_menu() {
    show_header
    
    echo -e "${BLUE}Available Operations:${NC}"
    echo "1) Push to GitHub"
    echo "2) Pull from GitHub"
    echo "3) Commit changes"
    echo "4) Repository status"
    echo "5) View commit log"
    echo "6) Create new branch"
    echo "7) Switch branch"
    echo "8) Clone repository"
    echo "9) Dry run push (show what would be pushed)"
    echo "0) Exit"
    
    echo ""
    read -p "Select operation: " operation
    
    case $operation in
        1) git_push ;;
        2) git_pull ;;
        3) git_commit ;;
        4) git_status ;;
        5) git_log ;;
        6) git_new_branch ;;
        7) git_switch_branch ;;
        8) git_clone ;;
        9) git_dry_run_push ;;
        0) exit 0 ;;
        *) echo -e "${RED}Invalid option${NC}" ;;
    esac
    
    echo ""
    read -p "Press Enter to return to menu..."
}

# Main loop
while true; do
    show_menu
done
