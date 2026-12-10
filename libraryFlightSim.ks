@LAZYGLOBAL OFF.
// libraryFlightSim.ks - what a simulated flight needs from the body it flies over, shared by launchUPFG and any later script
// that predicts a flight (a landing, for one). Functions only: loop loads it (it is a critical file).
// Everything is passed in a lexicon, so a script holds no file-level state that these functions need.
//
// The atmosphere is a lexicon made by atmosphereBuild:
//		Exists			TRUE if the body has an atmosphere
//		Height			m, the top of the atmosphere (0 without one)
//		Steps			the number of intervals of the tables
//		Spacing			m between the entries of the tables
//		Pressure		the table of pressure (atmospheres), Steps + 1 entries from the ground up
//		Density			the table of density (kg/m^3), the same
//		SeaPressure		the pressure at the ground (atmospheres), 0 without an atmosphere
//		Rows			one list for each entry, LIST("Atmosphere", altitude, pressure, temperature, density), for a log
// The tables are read from the game once (that takes a while), and the lookups afterwards are plain interpolation.

// the number of intervals of the tables
GLOBAL atmosphereTableSteps IS 70.

// Tables of pressure and density against altitude, above the ground, for a body
FUNCTION atmosphereBuild {
	PARAMETER bodyToUse IS SHIP:BODY.
	LOCAL air IS LEXICON("Exists", bodyToUse:ATM:EXISTS, "Height", 0, "Steps", atmosphereTableSteps, "Spacing", 0,
		"Pressure", LIST(), "Density", LIST(), "SeaPressure", 0, "Rows", LIST()).
	IF NOT air["Exists"] RETURN air.
	SET air["Height"] TO bodyToUse:ATM:HEIGHT.
	SET air["Spacing"] TO air["Height"] / air["Steps"].
	LOCAL tableIndex IS 0.
	UNTIL tableIndex > air["Steps"] {
		LOCAL tableAltitude IS tableIndex * air["Spacing"].
		LOCAL tablePressure IS bodyToUse:ATM:ALTITUDEPRESSURE(tableAltitude).
		LOCAL tableTemperature IS bodyToUse:ATM:ALTITUDETEMPERATURE(tableAltitude).
		LOCAL tableDensity IS 0.
		IF tableTemperature > 0 SET tableDensity TO tablePressure * CONSTANT:ATMTOKPA * 1000 * bodyToUse:ATM:MOLARMASS / (CONSTANT:IDEALGAS * tableTemperature).
		air["Pressure"]:ADD(tablePressure).
		air["Density"]:ADD(tableDensity).
		air["Rows"]:ADD(LIST("Atmosphere", tableAltitude, tablePressure, tableTemperature, tableDensity)).
		SET tableIndex TO tableIndex + 1.
	}
	SET air["SeaPressure"] TO air["Pressure"][0].
	RETURN air.
}

// The pressure (atmospheres) or the density (kg/m^3) at a height above the ground, from the tables of atmosphereBuild:
// tableName is "Pressure" or "Density". It is 0 above the atmosphere and without one.
FUNCTION atmosphereValue {
	PARAMETER air, tableName, atAltitude.
	IF NOT air["Exists"] OR atAltitude >= air["Height"] RETURN 0.
	LOCAL tableList IS air[tableName].
	IF atAltitude <= 0 RETURN tableList[0].
	LOCAL tablePosition IS atAltitude / air["Spacing"].
	LOCAL lowIndex IS FLOOR(tablePosition).
	IF lowIndex >= air["Steps"] RETURN tableList[air["Steps"]].
	RETURN tableList[lowIndex] + (tableList[lowIndex + 1] - tableList[lowIndex]) * (tablePosition - lowIndex).
}

// ---------------------------------------------------------------- drag
// Drag is one drag area (the drag coefficient times the area, m^2) and the dynamic pressure of the air: no lift, wind or
// change with Mach number. The force is the dynamic pressure times the drag area.

// the drag area that is used when none is given: an estimate from the mass of the ship, in kg
FUNCTION dragAreaEstimate {
	PARAMETER shipMass.
	RETURN 0.155 * (shipMass / 1000) ^ (2 / 3).
}

// The drag area to use for a setting: "Default" (a String) estimates it from the mass in kg, and a number is used as it is
FUNCTION dragAreaFor {
	PARAMETER areaSetting, shipMass.
	IF areaSetting:TYPENAME = "String" RETURN dragAreaEstimate(shipMass).
	RETURN areaSetting.
}

// the dynamic pressure (Pa) of air of a density (kg/m^3) moving past at a speed (m/s)
FUNCTION dynamicPressureOf {
	PARAMETER airDensity, speedInAir.
	RETURN 0.5 * airDensity * speedInAir * speedInAir.
}

// the deceleration (m/s^2) that drag causes for each (m/s)^2 of airspeed, for a mass in kg. Multiplied by the speed squared, it is the drag
FUNCTION dragPerSpeedSquared {
	PARAMETER airDensity, dragArea, shipMass.
	RETURN 0.5 * airDensity * dragArea / shipMass.
}
// ---------------------------------------------------------------- one step of a simulated flight
// What a simulated flight does at each step, shared by the flights of launchUPFG and anything that predicts another: read the
// air and the engines at the state, then advance the state by one midpoint step. What decides the direction to point in, when
// to stop and what to record belongs to the script that flies. The state is the one of libraryVehicle.ks (vehicleNewState).
// Needs librarySolvers.ks (burnGravity) and libraryVehicle.ks.
//
// The environment is a lexicon made by flightSimEnvironment:
//		BodyRadius, BodyMu		of the body flown over (m, m^3/s^2)
//		Air						the atmosphere of atmosphereBuild
//		SpinAxis				the rotation of the body and its air, rad/s, in the frame of the positions
//		DragArea				m^2 (the drag factor of a flight's errors multiplies it)
//		GLimit					the acceleration felt on board that the throttle holds, m/s^2

FUNCTION flightSimEnvironment {
	PARAMETER bodyRadiusValue, bodyMuValue, air, spinAxis, dragAreaValue, gLimit.
	RETURN LEXICON("BodyRadius", bodyRadiusValue, "BodyMu", bodyMuValue, "Air", air, "SpinAxis", spinAxis, "DragArea", dragAreaValue, "GLimit", gLimit).
}

// The state's surroundings: "Position" and "Velocity" (as in the state), "Up", "Height" (above the ground, m), "AirVelocity"
// (relative to the air), "Speed" (its size), "Density" (kg/m^3) and "Load" (dynamic pressure, Pa)
FUNCTION flightSimAir {
	PARAMETER env, flightState.
	LOCAL shipPosition IS flightState["Position"].
	LOCAL shipVelocity IS flightState["Velocity"].
	LOCAL heightNow IS shipPosition:MAG - env["BodyRadius"].
	LOCAL airVelocity IS shipVelocity - VCRS(env["SpinAxis"], shipPosition).
	LOCAL airDensity IS atmosphereValue(env["Air"], "Density", heightNow).
	RETURN LEXICON("Position", shipPosition, "Velocity", shipVelocity, "Up", shipPosition:NORMALIZED, "Height", heightNow,
		"AirVelocity", airVelocity, "Speed", airVelocity:MAG, "Density", airDensity, "Load", dynamicPressureOf(airDensity, airVelocity:MAG)).
}

// What the engines and the throttle give at the state, with the throttle holding the g limit as far as the engines allow it. errors
// has the "Thrust" and "Drag" factors of a flight with errors (1 and 1 for none). "Engines" is vehicleEngines' set,
// "Mass" (kg), "DragScale" (the deceleration for each (m/s)^2 of airspeed), "Throttle", "Thrust" (N), "Flow" (kg/s),
// "DrawRate" (vehicleDrawRates), and "StepLimit", the longest step that does not run past a tank running dry, an engine
// starting or the thrust of spooling engines changing too much
FUNCTION flightSimPower {
	PARAMETER env, vehicle, flightState, air, errors.
	LOCAL engineSet IS vehicleEngines(vehicle, flightState, atmosphereValue(env["Air"], "Pressure", air["Height"]), FALSE, 2).
	LOCAL thrustFactor IS errors["Thrust"].
	LOCAL currentMass IS vehicleMass(vehicle, flightState).
	LOCAL dragScale IS 0.
	IF air["Density"] > 0 SET dragScale TO dragPerSpeedSquared(air["Density"], env["DragArea"] * errors["Drag"], currentMass).
	// Drag works against the thrust, so the thrust may be that much above the limit on what is felt
	LOCAL throttleSetting IS vehicleThrottleWanted(engineSet, currentMass, env["GLimit"] + dragScale * air["Speed"] * air["Speed"], thrustFactor).
	SET throttleSetting TO MAX(engineSet["LowestThrottle"], MIN(1, throttleSetting)).
	LOCAL drawRate IS vehicleDrawRates(engineSet, throttleSetting).
	LOCAL stepLimit IS 1E9.
	FOR tankIndex IN drawRate:KEYS {
		IF drawRate[tankIndex] > 0 SET stepLimit TO MIN(stepLimit, MAX(0.001, (flightState["Fuel"][tankIndex] - 0.4) / drawRate[tankIndex])).
	}
	IF engineSet["Pending"] SET stepLimit TO MIN(stepLimit, MAX(0.001, engineSet["PendingUntil"] - flightState["Clock"])).
	// the thrust of engines that are spooling up is taken at the start of the step, so the steps are short meanwhile
	IF engineSet["Spooling"] SET stepLimit TO MIN(stepLimit, 0.25).
	RETURN LEXICON("Engines", engineSet, "Mass", currentMass, "DragScale", dragScale, "Throttle", throttleSetting,
		"Thrust", (engineSet["FixedThrust"] + throttleSetting * engineSet["VariableThrust"]) * thrustFactor,
		"Flow", engineSet["FixedFlow"] + throttleSetting * engineSet["VariableFlow"], "DrawRate", drawRate, "StepLimit", stepLimit).
}

// what is felt on board, m/s^2: everything but gravity, with the ship pointing along aimDir
FUNCTION flightSimFelt {
	PARAMETER forces, air, aimDir.
	RETURN (aimDir * (forces["Thrust"] / forces["Mass"]) - air["AirVelocity"] * (forces["DragScale"] * air["Speed"])):MAG.
}

// Advances the state by stepTime in one midpoint step: gravity, thrust along aimDir and drag, and the propellant drawn. aimMode
// says how the direction of thrust is carried to the middle of the step: "Fixed" keeps aimDir, "Radial" points up there, and
// "Prograde" points along the velocity through the air there, turned offsetAngle degrees toward up
FUNCTION flightSimAdvance {
	PARAMETER env, flightState, air, forces, aimDir, aimMode, offsetAngle, dragFactor, stepTime.
	LOCAL shipPosition IS air["Position"].
	LOCAL shipVelocity IS air["Velocity"].
	LOCAL bodyMuValue IS env["BodyMu"].
	LOCAL totalThrust IS forces["Thrust"].
	LOCAL firstAccel IS burnGravity(shipPosition, bodyMuValue) + aimDir * (totalThrust / forces["Mass"]) - air["AirVelocity"] * (forces["DragScale"] * air["Speed"]).
	LOCAL middlePosition IS shipPosition + shipVelocity * (stepTime / 2).
	LOCAL middleVelocity IS shipVelocity + firstAccel * (stepTime / 2).
	LOCAL middleAir IS middleVelocity - VCRS(env["SpinAxis"], middlePosition).
	LOCAL middleMass IS forces["Mass"] - forces["Flow"] * stepTime / 2.
	LOCAL middleAim IS aimDir.
	IF aimMode = "Prograde" {
		SET middleAim TO middleAir:NORMALIZED.
		IF offsetAngle <> 0 {
			LOCAL pitchAxis IS VXCL(middleAim, middlePosition:NORMALIZED):NORMALIZED.
			SET middleAim TO middleAim * COS(offsetAngle) + pitchAxis * SIN(offsetAngle).
		}
	} ELSE IF aimMode = "Radial" SET middleAim TO middlePosition:NORMALIZED.
	LOCAL middleDrag IS 0.
	IF air["Density"] > 0 SET middleDrag TO dragPerSpeedSquared(atmosphereValue(env["Air"], "Density", middlePosition:MAG - env["BodyRadius"]), env["DragArea"] * dragFactor, middleMass).
	LOCAL middleAccel IS burnGravity(middlePosition, bodyMuValue) + middleAim * (totalThrust / middleMass) - middleAir * (middleDrag * middleAir:MAG).
	SET flightState["Position"] TO shipPosition + middleVelocity * stepTime.
	SET flightState["Velocity"] TO shipVelocity + middleAccel * stepTime.
	SET flightState["Clock"] TO flightState["Clock"] + stepTime.
	LOCAL drawRate IS forces["DrawRate"].
	FOR tankIndex IN drawRate:KEYS SET flightState["Fuel"][tankIndex] TO MAX(0, flightState["Fuel"][tankIndex] - drawRate[tankIndex] * stepTime).
}