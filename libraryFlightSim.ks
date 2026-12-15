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
// ---------------------------------------------------------------- stock drag of any ship, engine first
// Nothing here is about one ship. The stock game changes the drag of a part with its "pseudo Reynolds number" (air density times
// airspeed) and with the Mach number, by curves of Physics.cfg. So the drag area is taken as
//		scale * Reynolds factor * shape(Mach)
// where "shape" is what those curves give for a blunt body with one face into the air and one away from it, and "scale" (m^2) is
// the only thing that depends on the ship. The script that flies measures it on the way down. This is stock drag only: FAR works
// differently.

// The curves of Physics.cfg that are used, as LIST(x, value, tangent in, tangent out)
GLOBAL dragReynoldsKeys IS LIST(LIST(0, 4, 0, -2975.412), LIST(0.0001, 3, -251.1479, -251.1479), LIST(0.01, 2, -19.63584, -19.63584),
	LIST(0.1, 1.2, -0.7846036, -0.7846036), LIST(1, 1, 0, 0), LIST(100, 1, 0, 0), LIST(200, 0.82, 0, 0),
	LIST(500, 0.86, 0.0001932119, 0.0001932119), LIST(1000, 0.9, 0.0000154299, 0.0000154299), LIST(10000, 0.95, 0, 0)).
GLOBAL dragMachKeys IS LIST(LIST(0, 0.5, 0, 0), LIST(0.85, 0.5, 0, 0), LIST(1.1, 1.3, 0, -0.008100224), LIST(2, 0.7, -0.1104858, -0.1104858),
	LIST(5, 0.6, 0, 0), LIST(10, 0.85, 0.02198264, 0.02198264), LIST(14, 0.9, 0.007694946, 0.007694946), LIST(25, 0.95, 0, 0)).
GLOBAL dragTipKeys IS LIST(LIST(0, 1, 0, 0), LIST(0.85, 1.19, 0.6960422, 0.6960422), LIST(1.1, 2.83, 0.730473, 0.730473), LIST(5, 4, 0, 0)).
GLOBAL dragTailKeys IS LIST(LIST(0, 1, 0, 0), LIST(0.85, 1, 0, 0), LIST(1.1, 0.25, -0.02215106, -0.02487721), LIST(1.4, 0.22, -0.03391732, -0.03391732),
	LIST(5, 0.15, -0.001198566, -0.001198566), LIST(25, 0.14, 0, 0)).
GLOBAL dragPowerKeys IS LIST(LIST(0, 1, 0, 0.00715953), LIST(0.85, 1.25, 0.7780356, 0.7780356), LIST(1.1, 2.5, 0.2492796, 0.2492796), LIST(5, 3, 0, 0)).
// the drag coefficient of a face of the blunt body
GLOBAL dragFaceCoefficient IS 0.8.

// A Unity curve (Hermite) at a value, held level outside its keys
FUNCTION curveValue {
	PARAMETER keyList, atValue.
	LOCAL lastIndex IS keyList:LENGTH - 1.
	IF atValue <= keyList[0][0] RETURN keyList[0][1].
	IF atValue >= keyList[lastIndex][0] RETURN keyList[lastIndex][1].
	LOCAL lowIndex IS 0.
	UNTIL atValue <= keyList[lowIndex + 1][0] SET lowIndex TO lowIndex + 1.
	LOCAL lowKey IS keyList[lowIndex].
	LOCAL highKey IS keyList[lowIndex + 1].
	LOCAL width IS highKey[0] - lowKey[0].
	LOCAL part IS (atValue - lowKey[0]) / width.
	LOCAL partSquared IS part * part.
	LOCAL partCubed IS partSquared * part.
	RETURN (2 * partCubed - 3 * partSquared + 1) * lowKey[1] + (partCubed - 2 * partSquared + part) * lowKey[3] * width +
		(3 * partSquared - 2 * partCubed) * highKey[1] + (partCubed - partSquared) * highKey[2] * width.
}

// How the drag of the blunt body changes with the Mach number (the scale that goes with it is in the drag environment)
FUNCTION dragShapeValue {
	PARAMETER machNow.
	RETURN curveValue(dragMachKeys, machNow) * (curveValue(dragTipKeys, machNow) + curveValue(dragTailKeys, machNow)) *
		dragFaceCoefficient ^ curveValue(dragPowerKeys, machNow).
}

// A first scale (m^2) for a ship that has not been measured yet, from the size of its box across the facing: what the game's own
// multipliers (0.8) give for faces of that size. It is often low, and is replaced by the measurement.
FUNCTION dragScaleFromSize {
	LOCAL shipBox IS SHIP:BOUNDS.
	LOCAL boxSize IS shipBox:RELMAX - shipBox:RELMIN.
	RETURN 0.8 * CONSTANT:PI / 4 * boxSize:X * boxSize:Y.
}

// What dragForceAt needs: the atmosphere of a body (atmosphereBuild), the speed of sound at each entry of its tables, the scale
// (see above, it can be changed later), and the two drag factors in evenly spaced tables, so that a lookup goes straight to its
// entry (a search entry by entry is too slow for a simulation that asks for the drag some hundreds of times). "MachFactors" is
// dragShapeValue at every 0.025 of a Mach number from 0 to 8, "ReynoldsFactors" DRAG_PSEUDOREYNOLDS at every 0.05 of the base 10
// logarithm of density times speed, from -4 to 4.
FUNCTION dragEnvironmentBuild {
	PARAMETER bodyToUse, dragScale.
	LOCAL air IS atmosphereBuild(bodyToUse).
	LOCAL soundList IS LIST().
	FOR tableRow IN air["Rows"] {
		// an entry of no temperature (the top of the atmosphere) has the one below it
		IF tableRow[3] > 0 soundList:ADD(SQRT(bodyToUse:ATM:ADIABATICINDEX * CONSTANT:IDEALGAS * tableRow[3] / bodyToUse:ATM:MOLARMASS)).
		ELSE soundList:ADD(soundList[soundList:LENGTH - 1]).
	}
	LOCAL machFactors IS LIST().
	FROM {LOCAL entry IS 0.} UNTIL entry > 320 STEP {SET entry TO entry + 1.} DO {
		machFactors:ADD(dragShapeValue(entry / 40)).
	}
	LOCAL reynoldsFactors IS LIST().
	FROM {LOCAL entry IS 0.} UNTIL entry > 160 STEP {SET entry TO entry + 1.} DO {
		reynoldsFactors:ADD(curveValue(dragReynoldsKeys, 10 ^ (entry / 20 - 4))).
	}
	RETURN LEXICON("Air", air, "Scale", dragScale, "Sound", soundList, "MachFactors", machFactors, "ReynoldsFactors", reynoldsFactors).
}

// The drag (N) at a height above the ground datum (m) and an airspeed (m/s). The lookups are written out here, not called, since
// kOS takes long over a function call.
FUNCTION dragForceAt {
	PARAMETER dragEnvironment, atAltitude, speedInAir.
	LOCAL air IS dragEnvironment["Air"].
	IF atAltitude >= air["Height"] OR speedInAir < 1 RETURN 0.
	LOCAL tablePosition IS MAX(0, atAltitude) / air["Spacing"].
	LOCAL lowIndex IS MIN(FLOOR(tablePosition), air["Steps"] - 1).
	LOCAL partFraction IS MIN(1, tablePosition - lowIndex).
	LOCAL densityList IS air["Density"].
	LOCAL airDensity IS densityList[lowIndex] + (densityList[lowIndex + 1] - densityList[lowIndex]) * partFraction.
	IF airDensity <= 0 RETURN 0.
	LOCAL soundList IS dragEnvironment["Sound"].
	LOCAL machPosition IS MIN(319.999, speedInAir / (soundList[lowIndex] + (soundList[lowIndex + 1] - soundList[lowIndex]) * partFraction) * 40).
	LOCAL machIndex IS FLOOR(machPosition).
	LOCAL machFactors IS dragEnvironment["MachFactors"].
	LOCAL dragArea IS machFactors[machIndex] + (machFactors[machIndex + 1] - machFactors[machIndex]) * (machPosition - machIndex).
	// the Reynolds factor is 1 from 1 to 100, where most of a flight is
	LOCAL densitySpeed IS airDensity * speedInAir.
	IF densitySpeed < 1 OR densitySpeed > 100 {
		LOCAL reynoldsPosition IS MAX(0, MIN(159.999, (LOG10(densitySpeed) + 4) * 20)).
		LOCAL entry IS FLOOR(reynoldsPosition).
		LOCAL reynoldsFactors IS dragEnvironment["ReynoldsFactors"].
		SET dragArea TO dragArea * (reynoldsFactors[entry] + (reynoldsFactors[entry + 1] - reynoldsFactors[entry]) * (reynoldsPosition - entry)).
	}
	RETURN 0.5 * airDensity * speedInAir * speedInAir * dragArea * dragEnvironment["Scale"].
}

// ---------------------------------------------------------------- thrust in an atmosphere
// The thrust of a list of engines together at five pressures from vacuum to the pressure at the ground, as LIST(pressure, thrust)
FUNCTION thrustTableBuild {
	PARAMETER engineList, seaPressure.
	LOCAL thrustTable IS LIST().
	FOR share IN LIST(0, 0.25, 0.5, 0.75, 1) {
		LOCAL total IS 0.
		FOR oneEngine IN engineList SET total TO total + oneEngine:POSSIBLETHRUSTAT(share * seaPressure).
		thrustTable:ADD(LIST(share * seaPressure, total)).
	}
	RETURN thrustTable.
}

// The thrust of a thrustTableBuild table at a pressure (atmospheres)
FUNCTION thrustTableValue {
	PARAMETER thrustTable, atPressure.
	IF atPressure <= 0 RETURN thrustTable[0][1].
	LOCAL lowIndex IS 0.
	UNTIL lowIndex >= thrustTable:LENGTH - 2 OR atPressure <= thrustTable[lowIndex + 1][0] SET lowIndex TO lowIndex + 1.
	LOCAL lowRow IS thrustTable[lowIndex].
	LOCAL highRow IS thrustTable[lowIndex + 1].
	RETURN lowRow[1] + (highRow[1] - lowRow[1]) * MIN(1, (atPressure - lowRow[0]) / MAX(0.000001, highRow[0] - lowRow[0])).
}
