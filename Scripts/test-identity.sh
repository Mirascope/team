# Sourced by device.sh and sign-rehearsal.sh. Isolate temporary personal builds.
signing_team=ZCU5K6F954
app_prefix=com.mirascope.team
build_folder=Device
if [[ -n ${TEAM_PERSONAL_ID:-} ]]; then
    [[ $TEAM_PERSONAL_ID =~ ^[A-Z0-9]{10}$ && $TEAM_PERSONAL_ID != "$signing_team" ]] || {
        echo "Expected a separate 10-character Personal Team ID." >&2; exit 2
    }
    [[ ${TEAM_TEST_SUFFIX:-} =~ ^[a-z0-9]{2,20}$ && -z ${TEAM_PROFILE:-} ]] || {
        echo "Set a short lowercase TEAM_TEST_SUFFIX and unset TEAM_PROFILE." >&2; exit 2
    }
    signing_team=$TEAM_PERSONAL_ID
    app_prefix=com.mirascope.team.duotest.$TEAM_TEST_SUFFIX
    build_folder="Personal-$signing_team-$TEAM_TEST_SUFFIX"
fi
