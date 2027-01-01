#!/usr/bin/env bash
# lib/advisor.sh
# ----------------------------------------------------------------------
# 3-2-1-1-0 Backup Strategy Advisor & Interactive Walkthrough
# ----------------------------------------------------------------------

# Colors for the UI
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color
BOLD='\033[1m'

advisor_walkthrough() {
    local score=0
    local answers=()

    clear
    echo -e "${BLUE}${BOLD}====================================================${NC}"
    echo -e "${BLUE}${BOLD}       🛡️  DATA SURVIVAL STRATEGY ADVISOR  🛡️       ${NC}"
    echo -e "${BLUE}${BOLD}====================================================${NC}"
    echo -e "\nMost people think 'backing up' is just copying files."
    echo -e "Professionals use the ${BOLD}3-2-1-1-0${NC} rule to ensure"
    echo -e "that no single disaster can wipe out their life's work.\n"
    echo -e "Let's audit your current setup. (y/n)\n"

    # --- Rule 1: 3 Copies ---
    echo -ne "${BOLD}1. THREE COPIES:${NC} Do you have the original data plus at least TWO separate backups? "
    read -r ans1
    answers+=("$ans1")
    [[ "$ans1" == "y" ]] && ((score += 20))

    # --- Rule 2: 2 Media ---
    echo -ne "${BOLD}2. TWO MEDIA:${NC} Are those backups on different media? (e.g., one USB, one Cloud/HDD) "
    read -r ans2
    answers+=("$ans2")
    [[ "$ans2" == "y" ]] && ((score += 20))

    # --- Rule 3: 1 Off-site ---
    echo -ne "${BOLD}3. ONE OFF-SITE:${NC} Is at least one copy physically in a different building? "
    read -r ans3
    answers+=("$ans3")
    [[ "$ans3" == "y" ]] && ((score += 20))

    # --- Rule 4: 1 Immutable (The Pro Step) ---
    echo -ne "${BOLD}4. ONE IMMUTABLE:${NC} Is one copy 'Air-Gapped' or immutable (can't be deleted/edited)? "
    read -r ans4
    answers+=("$ans4")
    [[ "$ans4" == "y" ]] && ((score += 20))

    # --- Rule 5: 0 Errors (The Verification Step) ---
    echo -ne "${BOLD}5. ZERO ERRORS:${NC} Do you regularly verify your backups (e.g., via SHA-256/Restore tests)? "
    read -r ans5
    answers+=("$ans5")
    [[ "$ans5" == "y" ]] && ((score += 20))

    # ------------------------------------------------------------------
    # FINAL SCORE & RECOMMENDATIONS
    # ------------------------------------------------------------------
    echo -e "\n${BLUE}${BOLD}----------------------------------------------------${NC}"
    echo -e "Your Data Survival Score: ${BOLD}$score%${NC}"

    if (( score == 100 )); then
        echo -e "${GREEN}${BOLD}🏆 GOD-TIER PROTECTION:${NC} Your data is virtually immortal."
    elif (( score >= 60 )); then
        echo -e "${GREEN}✅ STRONG PROTECTION:${NC} You are safer than 90% of users."
    elif (( score >= 40 )); then
        echo -e "${YELLOW}⚠️ MODERATE RISK:${NC} You have basics covered, but a single event could still be fatal."
    else
        echo -e "${RED}🚨 CRITICAL RISK:${NC} You are one hardware failure or accident away from total loss."
    fi
    echo -e "${BLUE}${BOLD}----------------------------------------------------${NC}\n"

    # --- Guided Improvement Walkthrough ---
    echo -e "${BOLD}How to improve your score:${NC}\n"

    if [[ "${answers[0]}" == "n" ]]; then
        echo -e "${YELLOW}→ Rule 1:${NC} Create a second backup. One is a copy; two is a backup."
    fi
    if [[ "${answers[1]}" == "n" ]]; then
        echo -e "${YELLOW}→ Rule 2:${NC} Stop putting all backups on the same brand of USB drive. Use a Cloud provider or NAS."
    fi
    if [[ "${answers[2]}" == "n" ]]; then
        echo -e "${YELLOW}→ Rule 3:${NC} A fire or flood in your home destroys everything there. Move one copy to a friend's house or the Cloud."
    fi
    if [[ "${answers[3]}" == "n" ]]; then
        echo -e "${YELLOW}→ Rule 4:${NC} Use 'Cold Storage'. Keep a drive unplugged in a safe. This stops ransomware from encrypting your backups."
    fi
    if [[ "${answers[4]}" == "n" ]]; then
        echo -e "${YELLOW}→ Rule 5:${NC} This tool's ${BOLD}--verify${NC} flag solves this. Use it every time you backup!"
    fi

    echo -e "\n${BLUE}Press any key to return to the main menu...${NC}"
    read -n 1
}