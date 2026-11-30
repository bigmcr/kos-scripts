@LAZYGLOBAL OFF.
FUNCTION createCommandList {
	// This function returns a LEXICON of functions that contain the following data
	// Lexicon key - STRING containing the name of the function
	// Lexicon value - LEXICON containing the following information
	// 								 key PossibleArgs, value integer - maximum possible number of arguments
	// 								 key RequiredArgs, value integer - minimum possible number of arguments
	//                 key Delegate, value function delegate that takes the appropriate number of arguments
	LOCAL possibleCommands IS LEXICON().
	LOCAL coreHighlight TO HIGHLIGHT(core:part, MAGENTA).
	SET coreHighlight:ENABLED TO FALSE.
	possibleCommands:ADD("debug", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On" SET debug TO TRUE.
		IF changeTo = "Off" SET debug TO FALSE.
		IF (changeTo = "Toggle") OR (changeTo = "T") SET debug TO NOT debug.
		RETURN "Debug is currently " + debug.
		})).
	rawArgumentCommands:ADD("debug").
	possibleCommands:ADD("mode", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Default".
		// a mode name is always text, even if it looks like a number or T or F
		SET changeTo TO changeTo:TOSTRING.
		IF (changeTo = "Default") OR (changeTo = "") SET loopMode TO "Default".
		ELSE SET loopMode TO changeTo.
		RETURN "LoopMode is currently " + loopMode.
		})).
	rawArgumentCommands:ADD("mode").
	possibleCommands:ADD("solar", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		LOCAL waitTime IS 2.
		IF changeTo = "On"  {SET PANELS TO  TRUE. WAIT waitTime. RETURN  "Panels turned on".}
		IF changeTo = "Off" {SET PANELS TO FALSE. WAIT waitTime. RETURN "Panels turned off".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET PANELS TO NOT PANELS. WAIT waitTime. RETURN "Panels toggled to " + PANELS.}
		IF changeTo = "" RETURN "Panels are currently " + PANELS.
		RETURN "Panels - invalid argument".
		})).
	rawArgumentCommands:ADD("solar").
	possibleCommands:ADD("panels", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		RETURN possibleCommands["solar"]["Delegate"](changeTo).
		})).
	rawArgumentCommands:ADD("panels").
	possibleCommands:ADD("RCS", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On"  {SET RCS TO  TRUE. RETURN  "RCS turned on".}
		IF changeTo = "Off" {SET RCS TO FALSE. RETURN "RCS turned off".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET RCS TO NOT RCS. RETURN "RCS toggled to " + RCS.}
		IF changeTo = "" RETURN "RCS is currently " + RCS.
		RETURN "RCS - invalid argument".
		})).
	rawArgumentCommands:ADD("RCS").
	// This sets which RCS thrusters of the current stage are enabled, and which axes they may be used for.
	// Helpful when you don't want RCS wasted on roll/yaw/pitch
	possibleCommands:ADD("RCSThrusters", LEXICON("PossibleArgs", 2, "RequiredArgs", 1, "Delegate", {
		PARAMETER changeTo IS "Enable".
		PARAMETER arg2 IS "Enable".
		LOCAL soloValue IS "".
		IF changeTo = "on" SET changeTo TO "Enable". IF changeTo = "off" SET changeTo TO "Disable".
		IF arg2 = "on"     SET arg2 TO "Enable".     IF arg2 = "off"     SET arg2 TO "Disable".
		IF changeTo = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:ENABLED TO TRUE.} RETURN "RCS thrusters Enabled".}
		IF changeTo = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:ENABLED TO FALSE.} RETURN "RCS thrusters Disabled".}
		IF changeTo = "Yaw" {
			IF arg2 = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:YAWENABLED TO TRUE.} RETURN "RCS thrusters yaw enabled".}
			IF arg2 = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:YAWENABLED TO FALSE.} RETURN "RCS thrusters yaw disabled".}
			IF arg2 = "Only" SET soloValue TO changeTo.
		}
		IF changeTo = "Pitch" {
			IF arg2 = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:PITCHENABLED TO TRUE.} RETURN "RCS thrusters pitch enabled".}
			IF arg2 = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:PITCHENABLED TO FALSE.} RETURN "RCS thrusters pitch disabled".}
			IF arg2 = "Only" SET soloValue TO changeTo.
		}
		IF changeTo = "Roll" {
			IF arg2 = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:ROLLENABLED TO TRUE.} RETURN "RCS thrusters roll enabled".}
			IF arg2 = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:ROLLENABLED TO FALSE.} RETURN "RCS thrusters roll disabled".}
			IF arg2 = "Only" SET soloValue TO changeTo.
		}
		IF changeTo = "Fore" {
			IF arg2 = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:FOREENABLED TO TRUE.} RETURN "RCS thrusters fore enabled".}
			IF arg2 = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:FOREENABLED TO FALSE.} RETURN "RCS thrusters fore disabled".}
			IF arg2 = "Only" SET soloValue TO changeTo.
		}
		IF changeTo = "Stbd" {
			IF arg2 = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:STARBOARDENABLED TO TRUE.} RETURN "RCS thrusters starboard enabled".}
			IF arg2 = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:STARBOARDENABLED TO FALSE.} RETURN "RCS thrusters starboard disabled".}
			IF arg2 = "Only" SET soloValue TO changeTo.
		}
		IF changeTo = "Top" {
			IF arg2 = "Enable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:TOPENABLED TO TRUE.} RETURN "RCS thrusters top enabled".}
			IF arg2 = "Disable" {FOR p IN shipInfo["CurrentStage"]["RCS"] {SET p:TOPENABLED TO FALSE.} RETURN "RCS thrusters top disabled".}
			IF arg2 = "Only" SET soloValue TO changeTo.
		}
		IF soloValue <> "" {
			FOR p IN shipInfo["CurrentStage"]["RCS"] {
				SET p:YAWENABLED TO soloValue = "Yaw".
				SET p:PITCHENABLED TO soloValue = "Pitch".
				SET p:ROLLENABLED TO soloValue = "Roll".
				SET p:FOREENABLED TO soloValue = "Fore".
				SET p:STARBOARDENABLED TO soloValue = "Stbd".
				SET p:TOPENABLED TO soloValue = "Top".
			}
			RETURN "RCS thrusters " + soloValue + " solo enabled".
		}
		RETURN "RCSThrusters - invalid argument".
		})).
	possibleCommands:ADD("SAS", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On"  {SET SAS TO  TRUE. RETURN  "SAS turned on".}
		IF changeTo = "Off" {SET SAS TO FALSE. RETURN "SAS turned off".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET SAS TO NOT SAS. RETURN "SAS toggled to " + SAS.}
		IF changeTo = "" RETURN "SAS is currently " + SAS.
		RETURN "SAS - invalid argument".
		})).
	rawArgumentCommands:ADD("SAS").
	possibleCommands:ADD("stopTime", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		// no argument: show the Max Stopping Time. A number: set it. "reset": re-measure how fast the ship can turn and set the
		// Max Stopping Time from it (the default if landed). The controls are moved for several seconds, so don't reset during a burn.
		PARAMETER newTime IS "".
		IF newTime = "" RETURN "Max Stopping time is " + STEERINGMANAGER:MAXSTOPPINGTIME.
		IF newTime:ISTYPE("String") AND newTime = "reset" {
			IF THROTTLE > 0 RETURN "stopTime reset - not while the engines are firing".
			updateStoppingTime(TRUE).
			LOCAL rcsText IS "off".
			IF shipInfo["Rotation"]["RCS"] SET rcsText TO "on".
			IF shipInfo["Rotation"]["Measured"] RETURN "Measured turn rate " + ROUND(shipInfo["Rotation"]["Accel"] * CONSTANT:RADTODEG, 3) + " deg/s^2 with RCS " + rcsText + ", Max Stopping time is " + ROUND(STEERINGMANAGER:MAXSTOPPINGTIME, 2).
			IF SHIP:STATUS = "LANDED" OR SHIP:STATUS = "PRELAUNCH" RETURN "Landed, Max Stopping time set to " + STEERINGMANAGER:MAXSTOPPINGTIME.
			RETURN "stopTime reset - ship did not turn, Max Stopping time left at " + STEERINGMANAGER:MAXSTOPPINGTIME.
		}
		IF NOT newTime:ISTYPE("Scalar") RETURN "stopTime - invalid argument".
		IF newTime <= 0 RETURN "stopTime - invalid argument".
		SET STEERINGMANAGER:MAXSTOPPINGTIME TO newTime.
		RETURN "Changed Max Stopping time to " + STEERINGMANAGER:MAXSTOPPINGTIME.
		})).
	possibleCommands:ADD("warp", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER newPermission IS "".
		IF newPermission = "" RETURN "Physics Warp Perm is currently " + (physicsWarpPerm + 1).
		// the levels shown to the operator are 1 to 4, and physicsWarpPerm is 0 to 3
		IF newPermission = "Up" {
			IF physicsWarpPerm < 3 SET physicsWarpPerm TO physicsWarpPerm + 1.
		} ELSE IF newPermission = "Down" {
			IF physicsWarpPerm > 0 SET physicsWarpPerm TO physicsWarpPerm - 1.
		} ELSE {
			LOCAL requested IS processScalarParameter(newPermission, errorValue).
			IF requested = errorValue OR requested < 1 OR requested > 4 RETURN "Warp - invalid argument".
			SET physicsWarpPerm TO ROUND(requested) - 1.
		}
		RETURN "Changed Physics Warp Perm to " + (physicsWarpPerm + 1).
		})).
	possibleCommands:ADD("physicsWarp", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER newPermission.
		RETURN possibleCommands["warp"]["Delegate"](newPermission).
		})).
	possibleCommands:ADD("GEAR", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On"  {SET GEAR TO  TRUE. RETURN  "Gear turned on".}
		IF changeTo = "Off" {SET GEAR TO FALSE. RETURN "Gear turned off".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET GEAR TO NOT GEAR. RETURN "Gear toggled to " + GEAR.}
		IF changeTo = "" RETURN "Gear is currently " + GEAR.
		RETURN "Gear - invalid argument".
		})).
	rawArgumentCommands:ADD("GEAR").
	possibleCommands:ADD("LIGHTS", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On"  {SET LIGHTS TO  TRUE. RETURN  "Lights turned on".}
		IF changeTo = "Off" {SET LIGHTS TO FALSE. RETURN "Lights turned off".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET LIGHTS TO NOT LIGHTS. RETURN "Lights toggled to " + LIGHTS.}
		IF changeTo = "" RETURN "Lights are currently " + LIGHTS.
		RETURN "Lights - invalid argument".
		})).
	rawArgumentCommands:ADD("LIGHTS").
	possibleCommands:ADD("RADIATORS", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On"  {SET RADIATORS TO  TRUE. RETURN  "Radiators turned on".}
		IF changeTo = "Off" {SET RADIATORS TO FALSE. RETURN "Radiators turned off".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET RADIATORS TO NOT RADIATORS. RETURN "Radiators toggled to " + RADIATORS.}
		IF changeTo = "" RETURN "Radiators are currently " + RADIATORS.
		RETURN "Radiators - invalid argument".
		})).
	rawArgumentCommands:ADD("RADIATORS").
	possibleCommands:ADD("DRILL", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER desiredState.
		IF desiredState = "On" 			{DRILLS  ON. RETURN "Drills started".}
		IF desiredState = "Off" 		{DRILLS OFF. RETURN "Drills stopped".}
		IF desiredState = "Deploy" 	{DEPLOYDRILLS  ON. WAIT 1.}
		IF desiredState = "Retract" {DEPLOYDRILLS OFF. WAIT 1.}
		IF (DEPLOYDRILLS) {
			IF DRILLS RETURN "Drills are deployed and running.".
			RETURN "Drills are deployed".
		} ELSE {
			IF DRILLS RETURN "Drills are retracted but running".
			RETURN "Drills are retracted and stopped".
		}
		})).
	possibleCommands:ADD("DRILLS", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER desiredState.
		RETURN possibleCommands["DRILL"]["Delegate"](desiredState).
		})).
	possibleCommands:ADD("AUGER", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER changeTo IS "Default".
		IF changeTo = "On" {
			FOR auger IN augerList auger:getModule("ELExtractor"):DOACTION("start auger",TRUE).
			RETURN "Augers have been turned ON".
		}
		IF changeTo = "Off" {
			FOR auger IN augerList auger:getModule("ELExtractor"):DOACTION("stop auger",TRUE).
			RETURN "Augers have been turned OFF".
		}
		RETURN "Augers - invalid arguments".
		})).
	possibleCommands:ADD("AUGERS", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER changeTo IS "Default".
		RETURN possibleCommands["AUGER"]["Delegate"](changeTo).
		})).
	possibleCommands:ADD("smelter", LEXICON("PossibleArgs", 2, "RequiredArgs", 1, "Delegate", {
		PARAMETER resourceNameOrAction.
		PARAMETER action IS "On".
		IF resourceNameOrAction = "On" {
			FOR smelter IN smelterList {smelter:getModule("ELConverter"):DOACTION("start metal conversion",TRUE). smelter:getModule("ELConverter"):DOACTION("toggle converter",TRUE).}.
			RETURN "Started smelting metal and melting scrap metal".
		}
		IF resourceNameOrAction = "Off" {
			FOR smelter IN smelterList {smelter:getModule("ELConverter"):DOACTION("stop metal conversion",TRUE). smelter:getModule("ELConverter"):DOACTION("toggle converter",FALSE).}.
			RETURN "Stopped smelting metal and melting scrap metal".
		}
		IF resourceNameOrAction = "Metal" {
			IF action = "On" {
				FOR smelter IN smelterList {smelter:getModule("ELConverter"):DOACTION("start metal conversion",TRUE).}.
				RETURN "Started Smelting Metal".
			}
			IF action = "Off" {
				FOR smelter IN smelterList {smelter:getModule("ELConverter"):DOACTION("stop metal conversion",TRUE).}.
				RETURN "Stopped Smelting Metal".
			}
		}
		IF resourceNameOrAction = "Scrap" {
			IF action = "On" {
				FOR smelter IN smelterList {smelter:getModule("ELConverter"):DOACTION("toggle converter",TRUE).}.
				RETURN "Started Melting Scrap Metal".
			}
			IF action = "Off" {
				FOR smelter IN smelterList {smelter:getModule("ELConverter"):DOACTION("toggle converter",FALSE).}.
				RETURN "Stopped Melting Scrap Metal".
			}
		}
		RETURN "Smelters - invalid arguments".
		})).
	possibleCommands:ADD("smelters", LEXICON("PossibleArgs", 2, "RequiredArgs", 1, "Delegate", {
		PARAMETER resourceNameOrAction.
		PARAMETER action IS "On".
		RETURN possibleCommands["smelter"]["Delegate"](resourceNameOrAction, action).
		})).
	possibleCommands:ADD("point", LEXICON("PossibleArgs", 3, "RequiredArgs", 2, "Delegate", {
		PARAMETER yawSetpoint.
		PARAMETER pitchSetpoint.
		PARAMETER rollSetpoint IS 0.
		IF NOT (yawSetpoint:ISTYPE("Scalar") AND pitchSetpoint:ISTYPE("Scalar") AND rollSetpoint:ISTYPE("Scalar")) RETURN "point - invalid argument".
		SET autoSteer TO "point," + yawSetpoint + "," + pitchSetpoint + "," + rollSetpoint.
		RETURN "Steering held to (" + ROUND(yawSetpoint) + "," + ROUND(pitchSetpoint) + "," + ROUND(rollSetpoint) + ")".
		})).
	possibleCommands:ADD("node", LEXICON("PossibleArgs", 4, "RequiredArgs", 1, "Delegate", {
		// note that NODE has syntax of (time, radial, normal, prograde).
		// this command rearranges that to be (prograde, normal, radial, time from now)
		PARAMETER arg1.
		PARAMETER arg2 IS 0.
		PARAMETER arg3 IS 0.
		PARAMETER arg4 IS 60.

		// if the first argument is "delete" or "remove", delete the next node.
		IF arg1 = "delete" OR arg1 = "remove" {
			IF HASNODE {
				REMOVE NEXTNODE.
				RETURN "Removed next node".
			} ELSE RETURN "No next node to delete!".
		}
		// If the first argument is not "delete" or "remove"
		ELSE {
			IF NOT (arg1:ISTYPE("Scalar") AND arg2:ISTYPE("Scalar") AND arg3:ISTYPE("Scalar") AND arg4:ISTYPE("Scalar")) RETURN "node - invalid arguments".
			ADD NODE(TIME:SECONDS + arg4, arg3, arg2, arg1).
			RETURN "Node created".
		}
		})).
	possibleCommands:ADD("ISRU", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On" SET ISRU TO TRUE.
		IF changeTo = "Off" SET ISRU TO FALSE.
		IF (changeTo = "Toggle") OR (changeTo = "T") SET ISRU TO NOT ISRU.
		RETURN "ISRU is currently " + ISRU.
		})).
	rawArgumentCommands:ADD("ISRU").
	possibleCommands:ADD("CONVERTER", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		RETURN possibleCommands["ISRU"]["Delegate"](changeTo).
		})).
	rawArgumentCommands:ADD("CONVERTER").
	// With the second argument TRUE, "On" waits 10 seconds for the equipment to deploy, watches how fast the tanks are
	// filling for another 10, and then warps until they should be full. Loop does not run while it waits.
	// The equipment is left running afterwards; use "mining Off" to stop it.
	possibleCommands:ADD("mining", LEXICON("PossibleArgs", 2, "RequiredArgs", 1, "Delegate", {
		PARAMETER changeTo.
		PARAMETER waitUntilFull IS FALSE.
		IF NOT waitUntilFull:ISTYPE("Boolean") RETURN "Mining - invalid arguments".
		IF changeTo = "Off" {ISRU OFF. RADIATORS OFF. FUELCELLS OFF. DEPLOYDRILLS OFF. RETURN "Surface mining stopped".}
		IF changeTo <> "On" RETURN "Mining - invalid arguments".
		ISRU ON. RADIATORS ON. FUELCELLS ON. DEPLOYDRILLS ON. WAIT 0.5. DRILLS ON.
		IF NOT waitUntilFull RETURN "Surface mining started".

		// give the equipment 10 seconds to deploy and get going before the first measurement
		WAIT 10.
		// measure how fast the tanks fill (the amount of room left in each is what counts)
		LOCAL sensingDelay IS 10.
		LOCAL resourceNames IS LIST("LiquidFuel", "Oxidizer", "MonoProp").
		LOCAL roomAtStart IS LEXICON().
		LOCAL roomAtEnd IS LEXICON().
		FOR eachName IN resourceNames {
			SET roomAtStart[eachName] TO 0.
			SET roomAtEnd[eachName] TO 0.
		}
		FOR eachResource IN SHIP:RESOURCES {
			IF roomAtStart:HASKEY(eachResource:NAME) SET roomAtStart[eachResource:NAME] TO eachResource:CAPACITY - eachResource:AMOUNT.
		}
		LOCAL startTime IS TIME:SECONDS.
		UNTIL TIME:SECONDS - startTime > sensingDelay {
			WAIT 0.
		}
		FOR eachResource IN SHIP:RESOURCES {
			IF roomAtEnd:HASKEY(eachResource:NAME) SET roomAtEnd[eachResource:NAME] TO eachResource:CAPACITY - eachResource:AMOUNT.
		}
		LOCAL timeRemaining IS 0.
		FOR eachName IN resourceNames {
			LOCAL rate IS (roomAtStart[eachName] - roomAtEnd[eachName]) / sensingDelay.
			IF rate > 0 SET timeRemaining TO MAX(timeRemaining, roomAtEnd[eachName] / rate).
		}
		IF timeRemaining <= 0 RETURN "Surface mining started. Not waiting, because no tank is filling".

		LOCAL targetTime IS TIME:SECONDS + timeRemaining.
		LOCAL timeLeft IS timeRemaining.
		SET KUNIVERSE:TIMEWARP:RATE TO 0.
		WAIT 0.1.
		SET KUNIVERSE:TIMEWARP:MODE TO "RAILS".
		// continue waiting until there is half a second or less of real time remaining
		UNTIL (timeLeft < 0.5) AND (KUNIVERSE:TIMEWARP:RATE = 1) {
			// if the rate is still changing, do nothing
			IF KUNIVERSE:TIMEWARP:ISSETTLED {
				// calculate how long it will take to get to the target value in real-world seconds
				SET timeLeft TO (targetTime - TIME:SECONDS) / (KUNIVERSE:TIMEWARP:RATE).
				// warp slower, if not at min rate
				IF (timeLeft < 1) AND (KUNIVERSE:TIMEWARP:RATE <> 1) {
					SET KUNIVERSE:TIMEWARP:WARP TO KUNIVERSE:TIMEWARP:WARP - 1.
				}
				// warp faster, if not at max rate - this assumes that the next rate is 10x faster than the current rate
				IF (timeLeft > 15) AND (KUNIVERSE:TIMEWARP:WARP <> KUNIVERSE:TIMEWARP:RAILSRATELIST:LENGTH - 1) {
					SET KUNIVERSE:TIMEWARP:WARP TO KUNIVERSE:TIMEWARP:WARP + 1.
				}
			}
			WAIT 0.
		}
		SET KUNIVERSE:TIMEWARP:WARP TO 0.
		RETURN "Surface mining started. Waited " + timeToString(timeRemaining) + ", the tanks should be full now".
		})).
	possibleCommands:ADD("FUELCELL", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On" SET FUELCELLS TO TRUE.
		IF changeTo = "Off" SET FUELCELLS TO FALSE.
		IF (changeTo = "Toggle") OR (changeTo = "T") SET FUELCELLS TO NOT FUELCELLS.
		RETURN "Fuelcell is currently " + FUELCELLS.
		})).
	rawArgumentCommands:ADD("FUELCELL").
	possibleCommands:ADD("FUELCELLS", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		RETURN possibleCommands["FUELCELL"]["Delegate"](changeTo).
		})).
	rawArgumentCommands:ADD("FUELCELLS").
	possibleCommands:ADD("OMNI", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER changeTo IS "On".
		IF changeTo = "On" {activateOmniAntennae(). RETURN "Omni antennae have been activated.".}
		IF changeTo = "Off" {deactivateOmniAntennae(). RETURN "Omni antennae have been deactivated.".}
		RETURN "Omni - invalid arguments".
		})).
	possibleCommands:ADD("DISH", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER changeTo IS "On".
		IF changeTo = "On" {activateDishAntennae(). RETURN "Dish antennae have been activated.".}
		IF changeTo = "Off" {deactivateDishAntennae(). RETURN "Dish antennae have been deactivated.".}
		RETURN "Dish - invalid arguments".
		})).
	possibleCommands:ADD("Highlight", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER changeTo IS "Toggle".
		IF changeTo = "On" {SET coreHighlight:ENABLED TO TRUE. RETURN "Core highlighting turned on.".}
		IF changeTo = "Off" {SET coreHighlight:ENABLED TO FALSE. RETURN "Core highlighting turned off.".}
		IF (changeTo = "Toggle") OR (changeTo = "T") {SET coreHighlight:ENABLED TO NOT coreHighlight:ENABLED. RETURN "Core highlighting toggled to " + coreHighlight:ENABLED.}
		IF changeTo = "" RETURN "Highlighting is currently " + coreHighlight:ENABLED.
		RETURN "Highlight - invalid argument".
		})).
	rawArgumentCommands:ADD("Highlight").
	possibleCommands:ADD("rename", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER newName.
		SET SHIP:NAME TO newName.
		RETURN "Ship renamed to " + SHIP:NAME.
		})).
	rawArgumentCommands:ADD("rename").
	possibleCommands:ADD("nameship", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER newName.
		RETURN possibleCommands["rename"]["Delegate"](newName).
		})).
	rawArgumentCommands:ADD("nameship").
	possibleCommands:ADD("warpToAltitude", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER desiredAltitude IS 10000.
		IF (processScalarParameter(desiredAltitude, errorValue) <> errorValue) {
			LOCAL warpAltitude IS processScalarParameter(desiredAltitude).
			IF (SHIP:BODY:ATM:EXISTS) SET warpAltitude TO MAX(SHIP:BODY:ATM:HEIGHT + 1000, warpAltitude).
			LOCAL timeToAlt IS timeToAltitude(warpAltitude).
			IF timeToAlt < 0 RETURN "Already passed " + distanceToString(warpAltitude) + " altitude!".
			warpToTime(TIME:SECONDS + MAX(0, timeToAlt)).
			RETURN "Warped to altitude of " + distanceToString(warpAltitude).
		}
		RETURN "warpToAltitude - invalid argument".
		})).
	possibleCommands:ADD("target", LEXICON("PossibleArgs", 2, "RequiredArgs", 0, "Delegate", {
		PARAMETER arg1 IS "".
		PARAMETER arg2 IS "".
		IF arg1 = "SET" {
			LOCAL possibleTargets IS LIST().
			LIST TARGETS IN possibleTargets.
			FOR possibleTarget IN possibleTargets {
				IF possibleTarget:NAME = arg2 {
					SET TARGET TO VESSEL(arg2). RETURN "Target now set to " + TARGET:NAME.
				}
			}
			LIST BODIES IN possibleTargets.
			FOR possibleTarget IN possibleTargets {
				IF possibleTarget:NAME = arg2 {
					SET TARGET TO BODY(arg2). RETURN "Target now set to " + TARGET:NAME.
				}
			}
			RETURN "Target set - invalid argument " + arg2.
		}
		IF arg1 = "UNSET" {
			SET TARGET TO "".
			RETURN "Target unset".
		}
		IF HASTARGET {
			IF arg1 = "" {
				SET autoSteer TO "target,".
				IF TARGET:ISTYPE("Part") OR TARGET:ISTYPE("DockingPort") RETURN "Steering locked to " + TARGET:TITLE + " on " + TARGET:SHIP:NAME.
				ELSE RETURN "Steering locked to " + TARGET:NAME.
			}
			IF arg1 = "anti" 													{SET autoSteer TO "target,anti".				RETURN "Steering locked to anti target".}
			IF arg1 = "retro" OR arg1 = "retrograde" 	{SET autoSteer TO "target,retrograde".	RETURN "Steering locked to target retrograde".}
			IF arg1 = "pro" OR arg1 = "prograde" 			{SET autoSteer TO "target,prograde". 		RETURN "Steering locked to target prograde".}
			IF arg1 = "facing" 												{SET autoSteer TO "target,facing".			RETURN "Steering locked to target facing".}
			IF arg1 = "antifacing" 										{SET autoSteer TO "target,antifacing".	RETURN "Steering locked to target anti facing".}
			RETURN "Target - invalid argument " + arg1.
		} ELSE {RETURN "Must have a target set.".}
		})).
	rawArgumentCommands:ADD("target").
	possibleCommands:ADD("hold",        LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET globalSteer TO SHIP:FACING. SET autoSteer TO "hold". RETURN "Steering held at current direction".})).
	possibleCommands:ADD("damp",        LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "damp". RETURN "Damping rotation".})).
	possibleCommands:ADD("up",          LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "up". RETURN "Steering locked to up".})).
	possibleCommands:ADD("down", 				LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "down". RETURN "Steering locked to down".})).
	possibleCommands:ADD("north", 			LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "north". RETURN "Steering locked to north".})).
	possibleCommands:ADD("south", 			LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "south". RETURN "Steering locked to south".})).
	possibleCommands:ADD("prograde", 		LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "prograde". RETURN "Steering locked to orbit prograde".})).
	possibleCommands:ADD("retrograde", 	LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "retrograde". RETURN "Steering locked to orbit retrograde".})).
	possibleCommands:ADD("radialin", 		LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "radialin". RETURN "Steering locked to radial in".})).
	possibleCommands:ADD("radialout", 	LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "radialout". RETURN "Steering locked to radial out".})).
	possibleCommands:ADD("normal", 			LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "normal". RETURN "Steering locked to normal".})).
	possibleCommands:ADD("antinormal",	LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "antinormal". RETURN "Steering locked to antinormal".})).
	possibleCommands:ADD("srfPro", 			LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "surfaceprograde". RETURN "Steering locked to surface prograde".})).
	possibleCommands:ADD("srfPrograde", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["srfPro"]["Delegate"]().})).
	possibleCommands:ADD("srfRetro", 		LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {SET autoSteer TO "surfaceretrograde". RETURN "Steering locked to surface retrograde".})).
	possibleCommands:ADD("srfRetrograde",	LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["srfRetro"]["Delegate"]().})).
	possibleCommands:ADD("landLift",		LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER invertRoll IS FALSE.
		IF NOT invertRoll SET autoSteer TO "landliftnormal".
		ELSE SET autoSteer TO "landliftreverse".
		RETURN "Roll control only enabled.".
		})).

	possibleCommands:ADD("maneuver", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER direct IS TRUE.
		IF HASNODE {
			IF direct SET autoSteer TO "maneuverdirect".
			ELSE SET autoSteer TO "maneuverinverse".
			RETURN "Steering locked to maneuver".
		}
		RETURN "No maneuver node to point to!".
		})).
	possibleCommands:ADD("distTgtPlane", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		IF NOT HASTARGET RETURN distanceToString(distanceFromPlane(0, FALSE), 4) + " to equatorial plane".
		RETURN distanceToString(distanceToTargetOrbitalPlane()*1000, 4) + " to target's orbital plane".
		})).
	possibleCommands:ADD("reboot", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		debugString("Reboot").
		REBOOT.
		})).
	possibleCommands:ADD("reboot.", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		possibleCommands["reboot"]["Delegate"]().
		REBOOT.
		})).

	// Brings the scripts on this ship up to date. With T, every script is installed again, even if it has not changed,
	// and the archive is built first if its build is missing or out of date.
	possibleCommands:ADD("update", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER forceAll IS FALSE.
		IF (connectionToKSC()) {
			RETURN syncScripts(forceAll)["message"].
		}
		RETURN "Not connected to KSC - cannot update scripts".
		})).

	// Leaves a flag that makes the next boot delete every local script and install them all again from the archive,
	// and then reboots. Nothing is changed unless the archive is connected and has a build that is current.
	// With T, everything else on the local drive (the command history, saved data and so on) is deleted as well.
	possibleCommands:ADD("reinstall", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER deleteEverything IS FALSE.
		IF NOT deleteEverything:ISTYPE("Boolean") RETURN "The argument must be T or F".
		IF NOT connectionToKSC() RETURN "Not connected to KSC - cannot reinstall".
		LOCAL state IS compareWithArchive().
		IF NOT state["hasBuild"] RETURN "No archive build: use build".
		IF state["buildStale"] <> "" RETURN "Build out of date: use build".
		LOG (CHOOSE "all" IF deleteEverything ELSE "reinstall") TO reinstallFlagPath.
		REBOOT.
		})).

	// Compile the scripts on the archive that changed (or all of them, with T) so that ships can install them
	possibleCommands:ADD("build", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER forceAll IS FALSE.
		RETURN buildArchive(forceAll).
		})).

	possibleCommands:ADD("listFiles", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		listFiles().
		RETURN "Files listed".
		})).

	possibleCommands:ADD("apoapsis", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER delayTime IS 10.
		IF delayTime < 0 SET delayTime TO 0.
		IF (NOT ORBIT:HASNEXTPATCH) OR (ORBIT:HASNEXTPATCH AND ETA:APOAPSIS < ORBIT:NEXTPATCHETA) {
			warpToTime(TIME:SECONDS + ETA:APOAPSIS - delayTime).
			RETURN "Warped to apoapsis - " + delayTime + " seconds".
		}
		RETURN "Orbit transitions before apoapsis!".
		})).
	possibleCommands:ADD("apo", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {PARAMETER delayTime IS 10. RETURN possibleCommands["Apoapsis"]["Delegate"](delayTime).})).


	possibleCommands:ADD("periapsis", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER delayTime IS 10.
		IF delayTime < 0 SET delayTime TO 0.
		IF (NOT ORBIT:HASNEXTPATCH) OR (ORBIT:HASNEXTPATCH AND ETA:PERIAPSIS < ORBIT:NEXTPATCHETA) {
			warpToTime(TIME:SECONDS + ETA:PERIAPSIS - delayTime).
			RETURN "Warped to periapsis - " + delayTime + " seconds".
		}
		RETURN "Orbit transitions before periapsis!".
		})).
	possibleCommands:ADD("peri", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {PARAMETER delayTime IS 10. RETURN possibleCommands["periapsis"]["Delegate"](delayTime).})).

	possibleCommands:ADD("transition", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER delayTime IS 10.
		IF delayTime < 0 SET delayTime TO 0.
		IF (ORBIT:HASNEXTPATCH) {
			warpToTime(TIME:SECONDS + ETA:TRANSITION - delayTime).
			RETURN "Warped to transition - " + delayTime + " seconds".
		}
		RETURN "Orbit has no transition!".
		})).
	possibleCommands:ADD("trans", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {PARAMETER delayTime IS 10. RETURN possibleCommands["transition"]["Delegate"](delayTime).})).

	possibleCommands:ADD("stage", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		stageFunction(0.5, false, true).
		RETURN "Manually Staged!".
		})).


	possibleCommands:ADD("hide", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		CORE:PART:GETMODULE("kOSProcessor"):DOEVENT("Close Terminal").
		RETURN "Terminal Hidden".
		})).

	possibleCommands:ADD("terminalSize", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		setTerminalSize().
		RETURN "Terminal size reset".
		})).

	possibleCommands:ADD("stageUpdate", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		// Recalculate the staging information for the ship, but do not log it to a file
		updateShipInfo().
		RETURN "shipInfo has been updated".
		})).

	possibleCommands:ADD("stageInfo", LEXICON("PossibleArgs", 2, "RequiredArgs", 0, "Delegate", {
		// Recalculate the staging information for the ship, and log it to a file
		// pause briefly to allow operator to see info on the screen.
		PARAMETER includeResources IS FALSE.
		PARAMETER logFileName IS "0:" + SHIP:NAME + " Info Stage " + STAGE:NUMBER + ".csv".
		IF includeResources:TYPENAME = "Boolean" AND logFileName:TYPENAME = "STRING" {
			updateShipInfo().
			IF connectionToKSC() {
				logShipInfo(includeResources, logFileName).
				WAIT 5.
				RETURN SHIP:NAME + " Info Stage " + STAGE:NUMBER + ".csv has been created.".
			} ELSE RETURN "No connection to home - no CSV file created".
		}
		RETURN "stageInfo - invalid arguments".
		})).
	possibleCommands:ADD("shipInfo", LEXICON("PossibleArgs", 2, "RequiredArgs", 0, "Delegate", {
		PARAMETER includeResources IS FALSE.
		PARAMETER logFileName IS "0:" + SHIP:NAME + " Info Stage " + STAGE:NUMBER + ".csv".
		RETURN possibleCommands["stageInfo"]["Delegate"](includeResources, logFileName). 
		})).

	possibleCommands:ADD("worldInfo", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		logWorldInfo().
		RETURN "Logged world info".
		})).

	possibleCommands:ADD("logActions", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {logAllActions(). RETURN "Action file created!".})).
	possibleCommands:ADD("log actions", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["logActions"]["Delegate"]().})).
	possibleCommands:ADD("actions", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["logActions"]["Delegate"]().})).

	possibleCommands:ADD("logParts", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {logAllParts(). RETURN "Part file created!".})).
	possibleCommands:ADD("log parts", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["logParts"]["Delegate"]().})).
	possibleCommands:ADD("parts", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["logParts"]["Delegate"]().})).

	possibleCommands:ADD("List bodies", LEXICON("PossibleArgs", 1, "RequiredArgs", 0, "Delegate", {
		PARAMETER logFileName IS "Bodies.csv".
		// Create and log to a file on the archive a list of all bodies and their properties.
		IF connectionToKSC() {
			LOG "Name,Description,Mass,Radius,Rotation Period,MU,SOI Radius" TO "0:" + logFileName.
			FOR bod in bodList {
				IF (bod:NAME = "Sun" OR bod:NAME = "Kerbol") {LOG bod:NAME + "," + bod:DESCRIPTION:REPLACE(",","") + "," + bod:MASS + "," + bod:RADIUS + "," + bod:ROTATIONPERIOD + "," + bod:MU + ",infinite" TO "0:" + logFileName.}
				ELSE LOG bod:NAME + "," + bod:DESCRIPTION:REPLACE(",","") + "," + bod:MASS + "," + bod:RADIUS + "," + bod:ROTATIONPERIOD + "," + bod:MU + "," + bod:SOIRADIUS TO "0:" + logFileName.
			}
			RETURN "0:" + logFileName + " file created!".
		}
		RETURN "No connection to KSC, so no list created".
		})).

	// point toward each of the bodies in the solar system, if needed.
	FOR bod in bodList {
		LOCAL selectedBody IS bod.
		possibleCommands:ADD(selectedBody:NAME, LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
			SET autoSteer TO selectedBody:NAME.
			RETURN "Steering locked to facing " + selectedBody:NAME.
			})).
	}

	possibleCommands:ADD("body", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {RETURN possibleCommands["down"]["Delegate"]().})).

	possibleCommands:ADD("setLockedSteering", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER setValue.
		setLockedSteering(setValue).
		IF setValue RETURN "Steering Locked!".
		RETURN "Steering Unlocked!".
	})).

	possibleCommands:ADD("setLockedThrottle", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER setValue.
		setLockedThrottle(setValue).
		IF setValue RETURN "Throttle Locked!".
		RETURN "Throttle Unlocked!".
	})).

	possibleCommands:ADD("setGlobalThrottle", LEXICON("PossibleArgs", 1, "RequiredArgs", 1, "Delegate", {
		PARAMETER setValue.
		SET globalThrottle TO MAX(0, MIN(1, setValue)).
		RETURN "Global Throttle set to " + globalThrottle.
	})).

	// Burns the engines for a given time, at a given throttle, in the direction that the ship is facing.
	// Passed the following:
	//			burnTime (scalar, seconds to burn for)
	//			throt (scalar, throttle from 0 to 1. The default is 1.)
	possibleCommands:ADD("burn", LEXICON("PossibleArgs", 2, "RequiredArgs", 1, "Delegate", {
		PARAMETER burnTime.
		PARAMETER throt IS 1.
		IF NOT burnTime:ISTYPE("Scalar") OR NOT throt:ISTYPE("Scalar") RETURN "burn - invalid argument".
		SET globalSteer TO SHIP:FACING.
		setLockedSteering(TRUE).
		setLockedThrottle(TRUE).
		SET globalThrottle TO throt.
		CLEARSCREEN.
		LOCAL startTime IS TIME:SECONDS.
		IF burnTime > 30 AND physicsWarpPerm {
			SET KUNIVERSE:timewarp:mode TO "PHYSICS".
			SET KUNIVERSE:timewarp:warp TO physicsWarpPerm.
		}
		UNTIL TIME:SECONDS - startTime >= burnTime {
			PRINT "Time remaining in burn:" AT (0,0).
			PRINT timeToString(burnTime - (TIME:SECONDS - startTime), 2):PADLEFT(23) + "     " AT (0, 1).
			WAIT 0.
		}
		SET SHIP:CONTROL:MAINTHROTTLE TO 0.
		endScript().
		RETURN "Burned for " + timeToString(burnTime).
		})).

	// Kill command - stops all control of the vehicle
	// intended to allow the operator to stop after entering one of the above commands
	possibleCommands:ADD("kill", LEXICON("PossibleArgs", 0, "RequiredArgs", 0, "Delegate", {
		endScript().
		RETURN "Automatic control disabled and reset".
		})).
	RETURN possibleCommands.
}
PRINT "Loop Commands Run!".


FUNCTION logWorldInfo {
		LOCAL message IS "".
		LOCAL fileName IS "BodyInfo.csv".
		IF NOT connectionToKSC() RETURN.
		SET fileName TO "0:" + fileName.
		IF EXISTS(fileName) DELETEPATH(fileName).
		SET message TO message + "Body Name," + SHIP:BODY:NAME + "" + CHAR(10).
		SET message TO message + "Body Description," + SHIP:BODY:DESCRIPTION + "" + CHAR(10).
		SET message TO message + "Body Mass," + SHIP:BODY:MASS*1000 + ",kg" + CHAR(10).
		SET message TO message + "Body Rotation Period," + SHIP:BODY:ROTATIONPERIOD + ",s" + CHAR(10).
		SET message TO message + "Body Radius," + SHIP:BODY:RADIUS + ",m" + CHAR(10).
		SET message TO message + "Body MU," + SHIP:BODY:MU + ",m^3/s^2" + CHAR(10).
		SET message TO message + "Body SOI Radius," + SHIP:BODY:SOIRADIUS + ",m" + CHAR(10).
		SET message TO message + "Body Current Distance," + SHIP:BODY:POSITION:MAG + ",m" + CHAR(10).
		LOG message TO fileName.
}
