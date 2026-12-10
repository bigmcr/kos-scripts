@LAZYGLOBAL OFF.
// libraryFlightCommon.ks - what every script that flies the ship on its own (launchUPFG, a later landing) keeps the same way:
// its settings and its logs. Functions only: loop loads it (it is a critical file). Needs library.ks (connectionToKSC).

// ---------------------------------------------------------------- settings
// The settings that a flying script shares, with their defaults, as a lexicon. A script makes one with flightDefaults, changes
// the values that it wants differently, and passes the lexicon (or the values) on to the libraries. The settings that only one
// script has stay with that script.
//		"MaxG"				the g limit, felt on board (thrust and drag together), in standard g (9.81 m/s^2) on every body. It is held by
//							throttling for as long as the engines allow it. Engines that cannot be throttled keep full thrust, and the
//							others do not go below their lowest throttle, so the acceleration can be above the limit.
//							flightCrewGLimit with crew aboard when the defaults are made, and otherwise flightNoGLimit (none)
//		"LimitStep"			s, the longest step of the guidance phases while the throttle holds the g limit
//		"DragArea"			m^2, drag coefficient times area. "Default" estimates it from the mass (dragAreaFor)
// How the engines respond (libraryVehicle.ks), the same for every engine. None of these has been measured, so they are 0, which is what the
// simulation assumed before they existed: the thrust is there as soon as the engine starts.
//		"SpoolUp"			s for the thrust to rise from nothing to full. The simulation ramps it, and guidance counts the same impulse
//		"SpoolDown"			s for the thrust to fall to nothing. Only the burn solver's stage list (vehicleBurnStages) uses it
//		"IgnitionDelay"		s from the staging that lights an engine to its first thrust, after the times of stagingGap
// Staging, as stagingGap (librarySolvers.ks) takes it. These are the flight-measured defaults of burnStageList
//		"Reaction"			s from a flameout to the STAGE command
//		"Command"			s for each STAGE command before the one that lights: its short wait and updateShipInfo
//		"UllageTime"		s. Without stock rockets, no coast is shorter than this
//		"RcsInCoast"		RCS on during a coast, to help the ship turn
//		"IgnitionGrace"		s after engines are lit before anything else is staged
//		"CutoffAdvance"		s that the engine cutoff is commanded early (a physics tick), beyond the time that one pass of the control
//							loop takes, since the engines stop a little after the command
// In flight
//		"GuideCycle"		s between guidance cycles
//		"FlownLogInterval"	s between rows of the flight log
//		"DisplayInterval"	s between the refreshes of the flight screen
//		"ScreenQuietTime"	s. The screen is left as it is for this long before the cutoff
//		"WarpStartDelay"	s after liftoff before physics warp starts (physics warp is allowed by physicsWarpPerm, library.ks)
//		"WarpCutoffLead"	s of time to go below which time is normal, up to the cutoff
GLOBAL flightCrewGLimit IS 3.		// g, the limit for a ship with crew aboard
GLOBAL flightNoGLimit IS 1000.		// g. No rocket reaches this, so a limit this high is no limit at all: the throttle stays full
FUNCTION flightDefaults {
	LOCAL gLimit IS flightNoGLimit.
	IF SHIP:CREW():LENGTH > 0 SET gLimit TO flightCrewGLimit.
	RETURN LEXICON("MaxG", gLimit, "LimitStep", 5, "DragArea", "Default",
		"SpoolUp", 0, "SpoolDown", 0, "IgnitionDelay", 0,
		"Reaction", 0.15, "Command", 1.2, "UllageTime", 5, "RcsInCoast", TRUE, "IgnitionGrace", 3, "CutoffAdvance", 0.02,
		"GuideCycle", 1, "FlownLogInterval", 1, "DisplayInterval", 0.5, "ScreenQuietTime", 2, "WarpStartDelay", 5, "WarpCutoffLead", 5).
}

// a g limit as text, "none" for flightNoGLimit or above
FUNCTION flightGLimitText {
	PARAMETER gLimit, decimals IS 2.
	IF gLimit >= flightNoGLimit RETURN "none".
	RETURN "" + ROUND(gLimit, decimals) + " g".
}

// ---------------------------------------------------------------- logging
// Logs carry two clocks: real-world time (KUNIVERSE:REALWORLDTIME), for timing studies, and game time (TIME:SECONDS), which falls
// behind real time when the game runs slowly. "Real Elapsed" is the real time since the context was made.
// A log context is a lexicon made by flightLogContext: "RealStart" and "GameStart", "Base" (the path that every log of the run
// starts with, "0:Logs/<program> <ship> <real time>"), "Summary" and "Timing" (paths), "LastReal" and "LastGame" (the time of the
// last step), "ScreenActive" (while a flight screen is up, reports go to its list of events and the terminal does not scroll) and
// "Events" (every report made while it was up).

FUNCTION flightLogContext {
	PARAMETER programName.
	LOCAL realNow IS KUNIVERSE:REALWORLDTIME.
	LOCAL basePath IS "0:Logs/" + programName + " " + SHIP:NAME:REPLACE(",", "") + " " + ROUND(realNow).
	RETURN LEXICON("RealStart", realNow, "GameStart", TIME:SECONDS, "Base", basePath, "Summary", basePath + " summary.txt",
		"Timing", basePath + " timing.csv", "LastReal", 0, "LastGame", 0, "ScreenActive", FALSE, "Events", LIST()).
}

// adds a line to a log, if the archive can be reached
FUNCTION flightLogWrite {
	PARAMETER logText, logPath.
	IF connectionToKSC() LOG logText TO logPath.
}

// the real time since the context was made, s
FUNCTION flightLogElapsed {
	PARAMETER logContext.
	RETURN ROUND(KUNIVERSE:REALWORLDTIME - logContext["RealStart"], 3).
}

// the time that a step finished, since the start and since the step before it, as a row of the timing log
FUNCTION flightLogTiming {
	PARAMETER logContext, stepName.
	LOCAL realNow IS flightLogElapsed(logContext).
	LOCAL gameNow IS ROUND(TIME:SECONDS - logContext["GameStart"], 3).
	flightLogWrite(stepName + "," + realNow + "," + ROUND(realNow - logContext["LastReal"], 3) + "," + gameNow + "," + ROUND(gameNow - logContext["LastGame"], 3), logContext["Timing"]).
	SET logContext["LastReal"] TO realNow.
	SET logContext["LastGame"] TO gameNow.
}

// prints a line and adds it to the summary log
FUNCTION flightLogReport {
	PARAMETER logContext, reportText.
	IF logContext["ScreenActive"] logContext["Events"]:ADD(reportText).
	ELSE PRINT reportText.
	flightLogWrite(reportText, logContext["Summary"]).
}

// joins a list of values with commas, for a CSV row
FUNCTION flightLogRow {
	PARAMETER rowValues.
	LOCAL rowText IS "".
	LOCAL firstValue IS TRUE.
	FOR rowValue IN rowValues {
		IF firstValue SET rowText TO "" + rowValue.
		ELSE SET rowText TO rowText + "," + rowValue.
		SET firstValue TO FALSE.
	}
	RETURN rowText.
}
