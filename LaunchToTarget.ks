@LAZYGLOBAL OFF.

// The name of the target, a body or a vessel. If it is not given, or is not found, the target that is selected is used,
// and if none is selected, the script waits until one is.
PARAMETER targetName IS "Default".

// The altitude of the parking orbit: 5 km above the atmosphere, or 25 km without one. A saved plan has its own
LOCAL finalAltitude IS 25000.
IF SHIP:BODY:ATM:EXISTS SET finalAltitude TO SHIP:BODY:ATM:HEIGHT + 5000.

CLEARSCREEN.

// The End key aborts the script (see abortKeyPressed in library.ks). It is looked at in every wait and warp, up to the moment that
// launchUPFG starts, which has its own. Nothing needs to be pressed for the launch to go ahead.
resetAbort().
PRINT "Press End to abort".

// If the name resolves to an orbitable, that is the target. The ship itself does not count.
IF targetName <> "Default" {
	LOCAL namedTarget IS resolveOrbitable("" + targetName).
	IF namedTarget:ISTYPE("Scalar") OR (namedTarget:ISTYPE("Vessel") AND namedTarget:NAME = SHIP:NAME) {
		PRINT "No target named " + targetName + " was found.".
		IF HASTARGET PRINT "Using the selected target, " + TARGET:NAME + ".".
	} ELSE {
		SET TARGET TO namedTarget.
		WAIT 0.
	}
}

IF NOT HASTARGET {
	PRINT "Select a target.".
	PRINT "One or the other must be true:".
	PRINT "    It must be in the current SOI".
	PRINT "    It must be on an intercept course with the current SOI.".
	UNTIL HASTARGET OR abortKeyPressed() {WAIT 0.}
	WAIT 0.5.
}

// Find the list of all orbits the target will have over time. There is no target if the wait for one was aborted.
LOCAL finalTargetOrbit IS "None".
LOCAL previousTargetOrbit IS 0.
IF HASTARGET {
	LOCAL orbits IS LIST().
	LOCAL targetOrbit IS TARGET:ORBIT.
	UNTIL NOT targetOrbit:HASNEXTPATCH {
		orbits:ADD(targetOrbit).
		SET targetOrbit TO targetOrbit:NEXTPATCH.
	}
	orbits:ADD(targetOrbit).

	// Scroll through the orbits and determine which orbits intersect the current SOI.
	// If there are more than one, stop at the first.
	FOR eachOrbit IN orbits {
		IF eachOrbit:HASNEXTPATCH AND eachOrbit:NEXTPATCH:BODY:NAME = SHIP:BODY:NAME {
			SET previousTargetOrbit TO eachOrbit.
		}
		IF eachOrbit:BODY:NAME = SHIP:BODY:NAME {
			SET finalTargetOrbit TO eachOrbit.
			BREAK.
		}
	}
}

// A target that never enters this SOI (a body orbiting something else, for instance) has no orbit here to park in.
// If transferCalc saved a launch plan on this ship's own disk for that target, launch into the plan's plane instead.
// The plan is for the target itself, or for the body the target orbits: for a moon, or a vessel orbiting another
// planet, transferCalc saves that planet as the destination.
// Returns "None" if the saved plan can be used for the current target, otherwise the reason it cannot (string).
FUNCTION savedPlanProblem {
	PARAMETER planPath.
	PARAMETER plan.
	IF NOT (TARGET:ISTYPE("Body") OR TARGET:ISTYPE("Vessel")) RETURN "the target is not a body or a vessel".
	IF NOT EXISTS(planPath) RETURN "no saved launch plan".
	IF NOT plan:ISTYPE("Lexicon") RETURN "the saved plan is not a lexicon".
	FOR requiredKey IN LIST("version", "departureBody", "destination", "inclination", "lan", "burnUT") {
		IF NOT plan:HASKEY(requiredKey) RETURN "the saved plan has no " + requiredKey.
	}
	LOCAL destinationMatches IS plan["destination"] = TARGET:NAME.
	// In steps: the Sun has no body, and OR does not short-circuit.
	IF TARGET:HASBODY {
		IF plan["destination"] = TARGET:BODY:NAME SET destinationMatches TO TRUE.
	}
	IF NOT destinationMatches RETURN "the saved plan is for " + plan["destination"].
	IF plan["version"] <> 1 RETURN "the saved plan is version " + plan["version"] + ", and only version 1 is understood".
	IF plan["departureBody"] <> SHIP:BODY:NAME RETURN "the saved plan departs from " + plan["departureBody"] + ", not " + SHIP:BODY:NAME.
	IF plan["burnUT"] <= TIME:SECONDS RETURN "the saved plan's ejection burn time has already passed".
	RETURN "None".
}

LOCAL planPath IS "1:transferPlan.json".
LOCAL plan IS LEXICON().
LOCAL usePlan IS FALSE.

// The plane to launch into. Both come from the target's orbit, unless a saved plan overrides them.
LOCAL launchInclination IS 0.
LOCAL launchLAN IS 0.

// Whether there is anything to launch into: the target's orbit in this SOI, or a saved plan for a target outside of it.
LOCAL canLaunch IS FALSE.
IF abortRequested {
	// aborted while waiting for a target, so there is no target to look at
} ELSE IF finalTargetOrbit = "None" {
	IF EXISTS(planPath) SET plan TO READJSON(planPath).
	LOCAL planProblem IS savedPlanProblem(planPath, plan).
	IF planProblem = "None" {
		PRINT "Target " + TARGET:NAME + " does not enter the current SOI, so there is no orbit here to park in.".
		PRINT "Using the saved launch plan for " + TARGET:NAME + " instead.".
		PRINT "Inclination:      " + ROUND(plan["inclination"], 3) + " deg".
		PRINT "LAN:              " + ROUND(plan["lan"], 3) + " deg".
		PRINT "Ejection burn at: " + plan["burnClock"] + " (" + plan["burnCalendar"] + "), in " + timeToString(plan["burnUT"] - TIME:SECONDS).
		PRINT "Launching into a circular orbit in this plane now, to wait there for the burn.".
		SET usePlan TO TRUE.
		SET canLaunch TO TRUE.
		// the orbit that the ejection burn was designed from, if the plan says and it is clear of the atmosphere
		IF plan:HASKEY("parkingAltitude") {
			LOCAL lowestAltitude IS 0.
			IF SHIP:BODY:ATM:EXISTS SET lowestAltitude TO SHIP:BODY:ATM:HEIGHT.
			IF plan["parkingAltitude"] > lowestAltitude SET finalAltitude TO plan["parkingAltitude"].
			ELSE PRINT "The plan's parking orbit is too low, so it is not used.".
		}
		PRINT "Parking orbit:    " + distanceToString(finalAltitude, 1).
		// The plan overrides the plane that would have come from the target's orbit.
		SET launchInclination TO plan["inclination"].
		SET launchLAN TO plan["lan"].
	} ELSE {
		PRINT "Chosen object does not enter current SOI - cannot find orbit to park in".
		IF planProblem <> "no saved launch plan" AND planProblem <> "the target is not a body or a vessel" PRINT "Saved launch plan not used: " + planProblem + ".".
	}
} ELSE {
	IF previousTargetOrbit = 0 {
		PRINT "Target is already within the current SOI.".
	} ELSE {
		PRINT "Target enters the current SOI in " + timeToString(previousTargetOrbit:NEXTPATCHETA).
	}
	SET canLaunch TO TRUE.
}
IF canLaunch {
	// With a saved plan there is no orbit of the target in this SOI to time the launch against, and the ship waits for the
	// ejection burn in orbit, so there is no timing wait at all. launchUPFG still waits for the launch site to pass
	// through the plane.
	IF NOT usePlan {
		// Figure out how long the target will remain within this SOI, and compare
		// that to how long a Hohmann transfer would take from a parking orbit
		// 5 km above the atmosphere up to the periapsis of the target's orbit
		// within this SOI.
		LOCAL entryETA IS 0.
		IF previousTargetOrbit <> 0 SET entryETA TO previousTargetOrbit:NEXTPATCHETA.

		LOCAL exitETAInitial IS 1000000000. // treat a target that never leaves this SOI as an unlimited window
		LOCAL exitETA IS 1000000000.
		IF finalTargetOrbit:HASNEXTPATCH SET exitETA TO finalTargetOrbit:NEXTPATCHETA.

		LOCAL durationInSOI IS exitETA - entryETA.

		LOCAL atmHeight IS 0.
		IF SHIP:BODY:ATM:EXISTS SET atmHeight TO SHIP:BODY:ATM:HEIGHT.
		LOCAL parkingRadius IS SHIP:BODY:RADIUS + atmHeight + 5000.
		LOCAL targetPeriRadius IS SHIP:BODY:RADIUS + finalTargetOrbit:PERIAPSIS.
		LOCAL transferSMA IS (parkingRadius + targetPeriRadius) / 2.
		LOCAL transferTime IS CONSTANT:PI * SQRT(transferSMA^3 / SHIP:BODY:MU).

		IF exitETA = exitETAInitial {
			PRINT "Target is in a bound orbit within this SOI.".
		} ELSE PRINT "Target will be within this SOI for " + timeToString(durationInSOI).
		PRINT "Hohmann transfer time to the target's periapsis: " + timeToString(transferTime).

		IF durationInSOI < 1.5 * transferTime {
			PRINT "SOI window is tight relative to the transfer time - launching immediately.".
		} ELSE {
			LOCAL waitTime IS entryETA - transferTime.
			IF waitTime > 0 {
				PRINT "SOI window has plenty of margin - waiting " + timeToString(waitTime) + " so launch happens one transfer time before the target arrives.".
				warpToTime(TIME:SECONDS + waitTime, abortKeyPressed@).
				WAIT 0.
				UNTIL (KUNIVERSE:TIMEWARP:ISSETTLED AND KUNIVERSE:TIMEWARP:RATE = 1) OR abortKeyPressed() {WAIT 0.}

				LOCAL oldVelocity IS SHIP:VELOCITY:ORBIT.
				WAIT 0.1.
				UNTIL (SHIP:VELOCITY:ORBIT - oldVelocity):MAG < 0.05 OR abortKeyPressed() {
					SET oldVelocity TO SHIP:VELOCITY:ORBIT.
					WAIT 0.1.
				}
			} ELSE {
				PRINT "SOI window has plenty of margin, and the target is already within one transfer time of entering - launching immediately.".
			}
		}

		SET launchInclination TO finalTargetOrbit:INCLINATION.
		SET launchLAN TO finalTargetOrbit:LAN.
	}

	// A last few seconds to abort before the launch starts.
	IF NOT abortRequested {
		PRINT "Launching in 5 seconds. Press End to abort".
		LOCAL launchStartTime IS TIME:SECONDS.
		WAIT UNTIL TIME:SECONDS >= launchStartTime + 5 OR abortKeyPressed().
	}
}

IF canLaunch AND NOT abortRequested {
	// A saved plan stays on the ship's disk, for the ejection burn and for another try if the launch is given up
	runShipOrArchive("launchUPFG", finalAltitude, launchInclination, launchLAN).
} ELSE {
	PRINT "Launch aborted!".
	WAIT 1.
	SET loopMessage TO "Launch aborted".
}
