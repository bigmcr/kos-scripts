@LAZYGLOBAL OFF.

// ============================================================================
// libraryVehicle.ks - the vehicle model: a ship as a list of groups (what is dropped together) and clusters (engines that
// light together), with the rules of when engines light, which tank they draw from and when a group is dropped. It is built
// from shipInfo (library.ks) and moves through a flight state that a simulation (launchUPFG.ks) or a guidance model copies and
// advances. vehiclePhases turns the rest of a flight into phases of constant thrust, and vehicleBurnStages turns those into the
// stage list that the burn solver takes (burnSolveSpec in librarySolvers.ks), so that a burn with drop tanks or parallel
// stages can be solved too.
//
// Needs library.ks (engineCapabilities, engineStats, correctFuelName, isSpentEngine, shipInfo, g_0) and librarySolvers.ks
// (stagingGap). It holds functions only. loop loads it (it is a critical file), and Exec.ks, launchUPFG.ks and multiPassBurn.ks use it: they plan
// a burn's stages from vehicleBurnPlan, which builds the vehicle from the ship as it is.
//
// A vehicle is a lexicon of
//   "Groups"         list in the order that the ship drops them: the first is dropped first, the last is never dropped. Each is a
//                    lexicon of "DropStage", "DryMass" (kg, without usable propellant), "Fuel" (kg of usable propellant),
//                    "FuelLines" (how many it holds), "OwnEngines" (how many engines it holds), "Engines", "ClampMass" and
//                    "StageIndex" (its shipInfo stage number)
//   "Clusters"       list of sets of engines that share a group, an ignition stage and a throttle lock. Each is a lexicon of
//                    "Group", "Ignition", "Throttleable", "MinThrottle", "Flow" (kg/s at full throttle), "Thrust" (list, N at each
//                    of the PressurePoints), "Tanks" (the groups it can draw from, in order), "Solid" (whether it burns solid
//                    propellant), "Restart" (whether all of them can be shut down and started again), "Count", "Liftoff"
//                    (whether it is lit when the model is built) and the response of its engines:
//                      "SpoolUp"       s for the thrust to rise from nothing to full after the engines start (0 = at once)
//                      "SpoolDown"     s for the thrust to fall from full to nothing after a shutdown (0 = at once)
//                      "IgnitionDelay" s from the command that lights the engines to the first thrust (0 = none)
//   "PressurePoints" the five pressures (atmospheres) that the thrust is given at
//   "LiftoffMass"    kg, of everything but the launch clamps
//   "HasAtmosphere", "AtmosphereHeight", "BodyRadius", "PartCount"
//   "Reaction", "Command", "LongWait", "ShortWait" - the times of a staging (see vehicleStaging)
//   "WalkSeparated"  set by vehiclePhases: whether the walk passed a separation whose engines could be lit later
//   "Notes"          list of texts about the ship that the caller may report
//   "KeepStage"      optional (-1 when not given): no staging of this number or lower is done, so what it would drop or light
//                    is not counted (a lander keeps the stage that has its legs, see vehicleBurnPlan)
//   "EngineRows"     list of lists, one per engine read, for a log
//
// A flight state (vehicleNewState) is a lexicon of "Clock" (s), "Position", "Velocity", "Fuel" (list, kg left in each group), "Lit"
// (list, for each cluster, whether it has been told to light), "StartAt" (list, for each cluster, the clock time that its thrust
// starts), "First" (the first group that is still attached), "StageNumber", "Stagings", "FirstStaging" and "Separation".
// ============================================================================

// The usable propellant of a stage of shipInfo, kg. "fuelMass" is what the stage's engines can use, which for a stage that
// is dropped from beside a burning core can include propellant in the core's tanks (see updateShipInfoResources), so it is
// held to the "PropellantMass" that is in the stage itself.
FUNCTION vehicleStageFuel {
	PARAMETER stageEntry.
	RETURN MAX(0, MIN(stageEntry["fuelMass"], stageEntry["PropellantMass"])).
}

// the engines that are part of a stage of shipInfo, and so leave with it. (The stage's "Engines" are the ones that burn
// its propellant, which for a stage of tanks alone are the engines of a later stage.)
FUNCTION vehicleStageEngines {
	PARAMETER stageEntry.
	LOCAL engineList IS LIST().
	FOR onePart IN stageEntry["FuelParts"] {
		IF onePart:TYPENAME = "Engine" {
			IF NOT isSpentEngine(onePart) engineList:ADD(onePart).
		}
	}
	RETURN engineList.
}

// Builds groups and clusters from shipInfo, which has to be up to date.
// Passed the following
//			litEngines (list of engines, the ones that are burning when the model is built: at liftoff, or in flight)
//			environment (lexicon of "HasAtmosphere", "SeaPressure" (atmospheres), "AtmosphereHeight" (m), "BodyRadius" (m))
//			overrides (lexicon, all optional)
//				"Reaction", "Command" - s, the staging times of stagingGap (defaults 0.15 and 1.2, the flight-measured ones)
//				"LongWait", "ShortWait" - s, the waits of stageFunction after parts drop in an atmosphere (or from a large ship) and
//				                          otherwise (defaults stagingLongWait and stagingShortWait, library.ks, which also decides
//				                          when the long wait applies: stagingNeedsLongWait)
//				"SpoolUp", "SpoolDown", "IgnitionDelay" - s, given to every cluster (default 0 for all, which is what a
//				                          simulation without them gives)
// Returns a vehicle (see the top of this file)
FUNCTION vehicleBuild {
	PARAMETER litEngines.
	PARAMETER environment.
	PARAMETER overrides IS LEXICON().

	LOCAL settings IS LEXICON("Reaction", 0.15, "Command", 1.2, "LongWait", stagingLongWait, "ShortWait", stagingShortWait, "SpoolUp", 0, "SpoolDown", 0, "IgnitionDelay", 0).
	FOR settingName IN settings:KEYS {
		IF overrides:HASKEY(settingName) SET settings[settingName] TO overrides[settingName].
	}
	LOCAL groups IS LIST().
	LOCAL clusters IS LIST().
	LOCAL pressurePoints IS LIST(0, 0.1, 0.25, 0.5, 1).
	LOCAL hasAtmosphere IS environment["HasAtmosphere"].
	LOCAL noteList IS LIST().
	LOCAL rowList IS LIST().
	LOCAL liftoffMass IS 0.
	LOCAL groupCount IS shipInfo["NumberOfStages"].
	LOCAL fuelLines IS 0.
	// the engines that light at liftoff, or that are burning when the model is built in flight
	LOCAL liftoffIds IS LEXICON().
	FOR oneEngine IN litEngines SET liftoffIds[oneEngine:UID] TO TRUE.

	// shipInfo numbers its stages with the one that is dropped first highest, so go from the highest down
	LOCAL stageIndex IS groupCount - 1.
	UNTIL stageIndex < 0 {
		LOCAL stageEntry IS shipInfo["Stage " + stageIndex].
		LOCAL groupMass IS stageEntry["CurrentMass"].
		IF stageIndex > 0 SET groupMass TO groupMass - shipInfo["Stage " + (stageIndex - 1)]["CurrentMass"].
		// launch clamps stay on the pad
		LOCAL clampMass IS 0.
		LOCAL groupLines IS 0.
		FOR onePart IN stageEntry["Parts"] {
			IF onePart:HASMODULE("LaunchClamp") SET clampMass TO clampMass + onePart:MASS * 1000.
			IF onePart:HASMODULE("CModuleFuelLine") SET groupLines TO groupLines + 1.
		}
		SET fuelLines TO fuelLines + groupLines.
		LOCAL ownEngines IS vehicleStageEngines(stageEntry).
		LOCAL usableMass IS vehicleStageFuel(stageEntry).
		groups:ADD(LEXICON("DropStage", stageEntry["DecoupledIn"], "DryMass", groupMass - usableMass - clampMass, "Fuel", usableMass,
			"OwnEngines", ownEngines:LENGTH, "Engines", ownEngines, "ClampMass", clampMass, "StageIndex", stageIndex,
			"FuelLines", groupLines)).
		SET liftoffMass TO liftoffMass + groupMass - clampMass.
		SET stageIndex TO stageIndex - 1.
	}

	IF fuelLines > 0 noteList:ADD("NOTE: " + fuelLines + " fuel lines, taken to be laid as for asparagus staging").

	IF hasAtmosphere {
		LOCAL seaPressure IS environment["SeaPressure"].
		SET pressurePoints TO LIST(0, seaPressure * 0.1, seaPressure * 0.25, seaPressure * 0.5, seaPressure).
	}
	LOCAL groupIndex IS 0.
	UNTIL groupIndex >= groups:LENGTH {
		// engineCapabilities (library.ks) is what fills shipInfo's "EngineData"
		FOR capability IN engineCapabilities(groups[groupIndex]["Engines"])["EngineData"] {
			LOCAL oneEngine IS capability["Engine"].
			LOCAL engineVacuumIsp IS oneEngine:VISP.
			LOCAL vacuumThrust IS oneEngine:POSSIBLETHRUSTAT(0) * 1000.
			LOCAL engineFlow IS engineStats(LIST(oneEngine))["mDotMax"].		// kg/s, with the thrust limiter
			IF engineFlow <= 0 AND engineVacuumIsp > 0 SET engineFlow TO vacuumThrust / (engineVacuumIsp * g_0).
			IF engineFlow > 0 AND vacuumThrust > 0 {
				LOCAL canThrottle IS capability["Throttleable"].
				LOCAL atLiftoff IS liftoffIds:HASKEY(oneEngine:UID).
				LOCAL isSolid IS FALSE.
				FOR fuelName IN oneEngine:CONSUMEDRESOURCES:KEYS {
					IF correctFuelName(fuelName) = "SolidFuel" SET isSolid TO TRUE.
				}
				LOCAL foundCluster IS -1.
				LOCAL clusterIndex IS 0.
				UNTIL clusterIndex >= clusters:LENGTH {
					LOCAL oneCluster IS clusters[clusterIndex].
					IF oneCluster["Group"] = groupIndex AND oneCluster["Ignition"] = oneEngine:STAGE AND oneCluster["Throttleable"] = canThrottle AND oneCluster["Liftoff"] = atLiftoff AND oneCluster["Solid"] = isSolid SET foundCluster TO clusterIndex.
					SET clusterIndex TO clusterIndex + 1.
				}
				IF foundCluster < 0 {
					clusters:ADD(LEXICON("Group", groupIndex, "Ignition", oneEngine:STAGE, "Throttleable", canThrottle,
						"Liftoff", atLiftoff, "MinThrottle", 0, "Flow", 0, "Thrust", LIST(0, 0, 0, 0, 0), "Tanks", LIST(),
						"Solid", isSolid, "Restart", TRUE, "Count", 0, "SpoolUp", settings["SpoolUp"], "SpoolDown", settings["SpoolDown"],
						"IgnitionDelay", settings["IgnitionDelay"])).
					SET foundCluster TO clusters:LENGTH - 1.
				}
				LOCAL cluster IS clusters[foundCluster].
				// an engine that is not lit yet uses one ignition to light, and needs another to start again
				LOCAL ignitionsNeeded IS 2.
				IF capability["Running"] SET ignitionsNeeded TO 1.
				IF NOT (canThrottle AND oneEngine:ALLOWRESTART) SET cluster["Restart"] TO FALSE.
				IF capability["Ignitions"] >= 0 AND capability["Ignitions"] < ignitionsNeeded SET cluster["Restart"] TO FALSE.
				SET cluster["Count"] TO cluster["Count"] + 1.
				SET cluster["Flow"] TO cluster["Flow"] + engineFlow.
				IF capability["MinThrottle"] > cluster["MinThrottle"] SET cluster["MinThrottle"] TO capability["MinThrottle"].
				LOCAL pointIndex IS 0.
				UNTIL pointIndex >= 5 {
					SET cluster["Thrust"][pointIndex] TO cluster["Thrust"][pointIndex] + oneEngine:POSSIBLETHRUSTAT(pressurePoints[pointIndex]) * 1000.
					SET pointIndex TO pointIndex + 1.
				}
				rowList:ADD(LIST("Engine", groupIndex, oneEngine:CONFIG:REPLACE(",", ""), oneEngine:STAGE, oneEngine:DECOUPLEDIN,
					vacuumThrust, oneEngine:POSSIBLETHRUSTAT(pressurePoints[4]) * 1000, engineVacuumIsp, oneEngine:ISPAT(pressurePoints[4]),
					engineFlow, capability["ThrustLimit"], canThrottle, capability["MinThrottle"], capability["Ignitions"],
					atLiftoff)).
			} ELSE noteList:ADD("WARNING: no thrust or fuel flow read for " + oneEngine:CONFIG).
		}
		SET groupIndex TO groupIndex + 1.
	}

	// the tanks of each cluster, in the order that they are drained: the drop tanks (groups without engines) that leave
	// before it does, and the groups with fuel lines that are still attached when it lights, then its own group
	FOR cluster IN clusters {
		LOCAL ownGroup IS cluster["Group"].
		LOCAL tankIndex IS 0.
		UNTIL tankIndex >= ownGroup {
			IF groups[tankIndex]["Fuel"] > 0 {
				LOCAL feeds IS groups[tankIndex]["OwnEngines"] = 0.
				IF groups[tankIndex]["FuelLines"] > 0 AND NOT cluster["Solid"] AND cluster["Ignition"] > groups[tankIndex]["DropStage"] SET feeds TO TRUE.
				IF feeds cluster["Tanks"]:ADD(tankIndex).
			}
			SET tankIndex TO tankIndex + 1.
		}
		IF groups[ownGroup]["Fuel"] > 0 cluster["Tanks"]:ADD(ownGroup).
		ELSE {
			SET tankIndex TO ownGroup + 1.
			UNTIL tankIndex >= groups:LENGTH {
				IF groups[tankIndex]["OwnEngines"] = 0 AND groups[tankIndex]["Fuel"] > 0 cluster["Tanks"]:ADD(tankIndex).
				SET tankIndex TO tankIndex + 1.
			}
		}
	}

	RETURN LEXICON("Groups", groups, "Clusters", clusters, "PressurePoints", pressurePoints, "LiftoffMass", liftoffMass,
		"HasAtmosphere", hasAtmosphere, "AtmosphereHeight", environment["AtmosphereHeight"], "BodyRadius", environment["BodyRadius"],
		"PartCount", shipInfo["PartCount"], "Reaction", settings["Reaction"], "Command", settings["Command"],
		"LongWait", settings["LongWait"], "ShortWait", settings["ShortWait"], "WalkSeparated", FALSE, "Notes", noteList,
		"EngineRows", rowList).
}

// the group that a cluster draws from now, -1 if it has nothing to burn
FUNCTION vehicleTank {
	PARAMETER flightState.
	PARAMETER cluster.
	FOR tankIndex IN cluster["Tanks"] {
		IF tankIndex >= flightState["First"] AND flightState["Fuel"][tankIndex] > 0.5 RETURN tankIndex.
	}
	RETURN -1.
}

// a new flight state, with the engines of the clusters that are lit when the vehicle is built lit and at full thrust
// Passed the following
//			vehicle (lexicon)
//			startPosition, startVelocity (vectors, relative to the body)
//			startStage (scalar, the stage number that the ship has)
FUNCTION vehicleNewState {
	PARAMETER vehicle.
	PARAMETER startPosition.
	PARAMETER startVelocity.
	PARAMETER startStage.
	LOCAL fuelList IS LIST().
	FOR oneGroup IN vehicle["Groups"] fuelList:ADD(oneGroup["Fuel"]).
	LOCAL litList IS LIST().
	LOCAL startList IS LIST().
	FOR cluster IN vehicle["Clusters"] {
		litList:ADD(cluster["Liftoff"]).
		// engines that are lit already have spooled up
		IF cluster["Liftoff"] startList:ADD(0 - cluster["SpoolUp"] - cluster["IgnitionDelay"]).
		ELSE startList:ADD(0).
	}
	RETURN LEXICON("Clock", 0, "Position", startPosition, "Velocity", startVelocity, "Fuel", fuelList, "Lit", litList,
		"StartAt", startList, "First", 0, "StageNumber", startStage, "Stagings", 0, "FirstStaging", -1,
		"Separation", LIST()).
}

// the total mass of what is still attached, kg
FUNCTION vehicleMass {
	PARAMETER vehicle.
	PARAMETER flightState.
	LOCAL groups IS vehicle["Groups"].
	LOCAL totalMass IS 0.
	LOCAL groupIndex IS flightState["First"].
	UNTIL groupIndex >= groups:LENGTH {
		SET totalMass TO totalMass + groups[groupIndex]["DryMass"] + flightState["Fuel"][groupIndex].
		SET groupIndex TO groupIndex + 1.
	}
	RETURN totalMass.
}

// Whether the rules of staging (stagingTrigger, library.ks) ask for the group nextGroup, the next to drop, to be dropped now.
// The facts are taken from the model the way stageIfNeeded takes them from the ship: a cluster is an engine that has flamed out
// when it is lit and has no propellant to draw, and a group holds what its tank holds. A tank counts as empty at half a kg
FUNCTION vehicleDropWanted {
	PARAMETER vehicle, flightState, nextGroup.
	// While the group still holds propellant, its engines draw from it (or from tanks that hold some), so the rules cannot ask for it yet. This is the common case, and is answered without building the facts
	IF vehicle["Groups"][nextGroup]["Fuel"] > 0 AND flightState["Fuel"][nextGroup] > 0.5 RETURN FALSE.
	LOCAL groups IS vehicle["Groups"].
	LOCAL clusters IS vehicle["Clusters"].
	LOCAL engineFacts IS LIST().
	LOCAL clusterIndex IS 0.
	UNTIL clusterIndex >= clusters:LENGTH {
		LOCAL cluster IS clusters[clusterIndex].
		IF cluster["Group"] >= flightState["First"] {
			LOCAL isLit IS flightState["Lit"][clusterIndex].
			engineFacts:ADD(LEXICON("Ignition", isLit, "Flameout", isLit AND vehicleTank(flightState, cluster) < 0,
				"Stage", cluster["Ignition"], "DecoupledIn", groups[cluster["Group"]]["DropStage"])).
		}
		SET clusterIndex TO clusterIndex + 1.
	}
	LOCAL stageFacts IS LIST().
	LOCAL groupIndex IS flightState["First"].
	UNTIL groupIndex >= groups:LENGTH {
		stageFacts:ADD(LEXICON("DecoupledIn", groups[groupIndex]["DropStage"], "Capacity", groups[groupIndex]["Fuel"], "Propellant", flightState["Fuel"][groupIndex])).
		SET groupIndex TO groupIndex + 1.
	}
	LOCAL trigger IS stagingTrigger(engineFacts, stageFacts, TRUE, flightState["StageNumber"], 0.50001).
	IF trigger["Reason"] <> "flameout" AND trigger["Reason"] <> "resources" RETURN FALSE.
	RETURN trigger["NextDrop"] = groups[nextGroup]["DropStage"].
}
// Builds the vehicle (vehicleBuild) from shipInfo, which has to be up to date, for a body: air is the atmosphere of
// atmosphereBuild (libraryFlightSim.ks), and settings the lexicon of flightDefaults (libraryFlightCommon.ks), of which the
// "Reaction", "Command", "SpoolUp", "SpoolDown" and "IgnitionDelay" are read
FUNCTION vehicleBuildFor {
	PARAMETER litEngines, air, bodyRadiusValue, settings.
	RETURN vehicleBuild(litEngines,
		LEXICON("HasAtmosphere", air["Exists"], "SeaPressure", air["SeaPressure"], "AtmosphereHeight", air["Height"], "BodyRadius", bodyRadiusValue),
		LEXICON("Reaction", settings["Reaction"], "Command", settings["Command"],
			"SpoolUp", settings["SpoolUp"], "SpoolDown", settings["SpoolDown"], "IgnitionDelay", settings["IgnitionDelay"])).
}
// Drops what has run dry and lights what comes next, the way stageIfNeeded does in flight. Engines in the same staging as
// the parts that drop light after the reaction time. Engines that need another staging also wait for stageFunction and the
// rebuild of shipInfo (stagingGap). The engines' own ignition delay comes after that.
// flightState["Separation"] is set to the clusters that were lit by their own staging after parts dropped: those could be
// lit later
FUNCTION vehicleStaging {
	PARAMETER vehicle.
	PARAMETER flightState.
	LOCAL groups IS vehicle["Groups"].
	LOCAL clusters IS vehicle["Clusters"].
	LOCAL keepStage IS -1.
	IF vehicle:HASKEY("KeepStage") SET keepStage TO vehicle["KeepStage"].
	LOCAL droppedNow IS FALSE.
	LOCAL working IS TRUE.
	UNTIL NOT working {
		SET working TO FALSE.
		// the next group to drop that has engines or propellant
		LOCAL nextGroup IS flightState["First"].
		LOCAL searching IS TRUE.
		UNTIL NOT searching {
			SET searching TO FALSE.
			IF nextGroup < groups:LENGTH - 1 {
				IF groups[nextGroup]["Fuel"] = 0 AND groups[nextGroup]["OwnEngines"] = 0 {
					SET nextGroup TO nextGroup + 1.
					SET searching TO TRUE.
				}
			}
		}
		IF nextGroup < groups:LENGTH - 1 {
			IF groups[nextGroup]["DropStage"] > keepStage AND vehicleDropWanted(vehicle, flightState, nextGroup) {
				SET droppedNow TO TRUE.
				SET flightState["First"] TO nextGroup + 1.
				SET flightState["StageNumber"] TO groups[nextGroup]["DropStage"].
				SET flightState["Stagings"] TO flightState["Stagings"] + 1.
				IF flightState["Stagings"] = 1 SET flightState["FirstStaging"] TO flightState["Clock"].
				LOCAL clusterIndex IS 0.
				UNTIL clusterIndex >= clusters:LENGTH {
					IF clusters[clusterIndex]["Group"] >= flightState["First"] AND clusters[clusterIndex]["Ignition"] >= flightState["StageNumber"] AND NOT flightState["Lit"][clusterIndex] {
						SET flightState["Lit"][clusterIndex] TO TRUE.
						SET flightState["StartAt"][clusterIndex] TO flightState["Clock"] + stagingGap(1, vehicle["Reaction"], vehicle["Command"]) + clusters[clusterIndex]["IgnitionDelay"].
					}
					SET clusterIndex TO clusterIndex + 1.
				}
				SET working TO TRUE.
			}
		}
		IF NOT working {
			// if nothing that is lit has anything to burn, light the next engines
			LOCAL anyBurning IS FALSE.
			LOCAL nextIgnition IS -1.
			LOCAL clusterIndex IS 0.
			UNTIL clusterIndex >= clusters:LENGTH {
				LOCAL cluster IS clusters[clusterIndex].
				IF cluster["Group"] >= flightState["First"] AND vehicleTank(flightState, cluster) >= 0 {
					IF flightState["Lit"][clusterIndex] SET anyBurning TO TRUE.
					ELSE IF cluster["Ignition"] > nextIgnition AND cluster["Ignition"] > keepStage SET nextIgnition TO cluster["Ignition"].
				}
				SET clusterIndex TO clusterIndex + 1.
			}
			IF NOT anyBurning AND nextIgnition >= 0 {
				// After parts drop, these engines need a second STAGE command. stageFunction waits longer after the first
				// one in an atmosphere or on a large ship.
				LOCAL stageCommands IS 1.
				IF droppedNow SET stageCommands TO 2.
				LOCAL commandTime IS vehicle["Command"].
				LOCAL inAtmosphere IS vehicle["HasAtmosphere"] AND flightState["Position"]:MAG - vehicle["BodyRadius"] < vehicle["AtmosphereHeight"].
				IF stagingNeedsLongWait(inAtmosphere, vehicle["PartCount"]) SET commandTime TO vehicle["Command"] + vehicle["LongWait"] - vehicle["ShortWait"].
				SET clusterIndex TO 0.
				UNTIL clusterIndex >= clusters:LENGTH {
					IF clusters[clusterIndex]["Group"] >= flightState["First"] AND clusters[clusterIndex]["Ignition"] = nextIgnition AND NOT flightState["Lit"][clusterIndex] {
						SET flightState["Lit"][clusterIndex] TO TRUE.
						SET flightState["StartAt"][clusterIndex] TO flightState["Clock"] + stagingGap(stageCommands, vehicle["Reaction"], commandTime) + clusters[clusterIndex]["IgnitionDelay"].
						IF droppedNow flightState["Separation"]:ADD(clusterIndex).
					}
					SET clusterIndex TO clusterIndex + 1.
				}
				SET flightState["StageNumber"] TO nextIgnition.
				SET working TO TRUE.
			}
		}
	}
}

// The thrust and propellant flow of the engines that are burning at an ambient pressure (atmospheres), at full throttle.
// Passed the following
//			vehicle, flightState (lexicons)
//			ambientPressure (scalar, atmospheres)
//			ignoreDelay (boolean, TRUE counts every lit engine, whenever it starts, at full thrust: for the thrust on the pad)
//			spoolMode (scalar, what is done with the spool up time of the engines)
//				0 - none: an engine thrusts fully from its start time
//				1 - equivalent: an engine thrusts fully from half its spool up time after its start time, which gives the
//				    same impulse as a linear rise (for the phases that guidance and the burn solver's stage list are made of)
//				2 - ramp: the thrust of an engine rises linearly over its spool up time (for a simulated flight, whose steps
//				    have to be short while it does: see "Spooling")
// Returns a lexicon of "VariableThrust" and "VariableFlow" (the engines that can be throttled), "FixedThrust" and "FixedFlow"
//		(those that cannot), "LowestThrottle", "Active" (list of LIST(tank, flow, throttleable)), "Pending" (whether engines
//		wait to start), "PendingUntil" (clock time of the first start), "Restart" (whether all that are active can start again),
//		"Spooling" (whether an engine is still rising to full thrust, mode 2 only), "SpoolUp" and "SpoolDown" (the longest of the
//		engines that are lit, for the burn solver)
FUNCTION vehicleEngines {
	PARAMETER vehicle.
	PARAMETER flightState.
	PARAMETER ambientPressure.
	PARAMETER ignoreDelay.
	PARAMETER spoolMode IS 1.
	LOCAL clusters IS vehicle["Clusters"].
	LOCAL pressurePoints IS vehicle["PressurePoints"].
	LOCAL lowPoint IS 0.
	LOCAL pointFraction IS 0.
	IF vehicle["HasAtmosphere"] AND ambientPressure > 0 {
		UNTIL lowPoint >= 3 OR ambientPressure <= pressurePoints[lowPoint + 1] SET lowPoint TO lowPoint + 1.
		SET pointFraction TO (ambientPressure - pressurePoints[lowPoint]) / (pressurePoints[lowPoint + 1] - pressurePoints[lowPoint]).
		SET pointFraction TO MAX(0, MIN(1, pointFraction)).
	}
	LOCAL variableThrust IS 0.
	LOCAL variableFlow IS 0.
	LOCAL fixedThrust IS 0.
	LOCAL fixedFlow IS 0.
	LOCAL lowestThrottle IS burnThrottleFloor.						// (library.ks, the floor that Exec's burn loop holds as well)
	LOCAL activeList IS LIST().
	LOCAL anyPending IS FALSE.
	LOCAL pendingUntil IS 0.
	LOCAL allRestart IS TRUE.
	LOCAL spooling IS FALSE.
	LOCAL longestSpoolUp IS 0.
	LOCAL longestSpoolDown IS 0.
	LOCAL clusterIndex IS 0.
	UNTIL clusterIndex >= clusters:LENGTH {
		LOCAL cluster IS clusters[clusterIndex].
		IF flightState["Lit"][clusterIndex] AND cluster["Group"] >= flightState["First"] {
			LOCAL tankIndex IS vehicleTank(flightState, cluster).
			IF tankIndex >= 0 {
				// when this cluster's thrust counts, and how much of it does now
				LOCAL startTime IS flightState["StartAt"][clusterIndex].
				LOCAL level IS 1.
				IF cluster["SpoolUp"] > 0 AND NOT ignoreDelay {
					IF spoolMode = 2 SET level TO MAX(0, MIN(1, (flightState["Clock"] - startTime) / cluster["SpoolUp"])).
					ELSE IF spoolMode = 1 SET startTime TO startTime + cluster["SpoolUp"] / 2.
				}
				IF ignoreDelay OR (flightState["Clock"] >= startTime - 0.001 AND level > 0) {
					LOCAL clusterThrust IS (cluster["Thrust"][lowPoint] + (cluster["Thrust"][lowPoint + 1] - cluster["Thrust"][lowPoint]) * pointFraction) * level.
					LOCAL clusterFlow IS cluster["Flow"] * level.
					IF level < 1 SET spooling TO TRUE.
					IF cluster["Throttleable"] {
						SET variableThrust TO variableThrust + clusterThrust.
						SET variableFlow TO variableFlow + clusterFlow.
						SET lowestThrottle TO MAX(lowestThrottle, cluster["MinThrottle"]).
					} ELSE {
						SET fixedThrust TO fixedThrust + clusterThrust.
						SET fixedFlow TO fixedFlow + clusterFlow.
					}
					activeList:ADD(LIST(tankIndex, clusterFlow, cluster["Throttleable"])).
					IF NOT cluster["Restart"] SET allRestart TO FALSE.
				} ELSE {
					IF NOT anyPending OR startTime < pendingUntil SET pendingUntil TO startTime.
					SET anyPending TO TRUE.
				}
				SET longestSpoolUp TO MAX(longestSpoolUp, cluster["SpoolUp"]).
				SET longestSpoolDown TO MAX(longestSpoolDown, cluster["SpoolDown"]).
			}
		}
		SET clusterIndex TO clusterIndex + 1.
	}
	RETURN LEXICON("VariableThrust", variableThrust, "VariableFlow", variableFlow, "FixedThrust", fixedThrust,
		"FixedFlow", fixedFlow, "LowestThrottle", MIN(lowestThrottle, 1), "Active", activeList, "Pending", anyPending,
		"PendingUntil", pendingUntil, "Restart", allRestart, "Spooling", spooling, "SpoolUp", longestSpoolUp,
		"SpoolDown", longestSpoolDown).
}

// The throttle that would give exactly an acceleration. Above 1 the engines cannot reach it, and below their lowest
// throttle they cannot get down to it (the fixed thrust may be more than it on its own).
FUNCTION vehicleThrottleWanted {
	PARAMETER engineSet.
	PARAMETER shipMass.
	PARAMETER accelLimit.
	PARAMETER thrustFactor.
	IF engineSet["VariableThrust"] <= 0 RETURN 1.
	RETURN (accelLimit * shipMass - engineSet["FixedThrust"] * thrustFactor) / (engineSet["VariableThrust"] * thrustFactor).
}

// the propellant drawn from each tank at a throttle, a lexicon of the tank's group to kg/s
FUNCTION vehicleDrawRates {
	PARAMETER engineSet.
	PARAMETER throttleSetting.
	LOCAL drawRate IS LEXICON().
	FOR oneUse IN engineSet["Active"] {
		LOCAL useFlow IS oneUse[1].
		IF oneUse[2] SET useFlow TO useFlow * throttleSetting.
		IF drawRate:HASKEY(oneUse[0]) SET drawRate[oneUse[0]] TO drawRate[oneUse[0]] + useFlow.
		ELSE drawRate:ADD(oneUse[0], useFlow).
	}
	RETURN drawRate.
}

// The rest of the flight as a list of phases, in vacuum, with an acceleration limit. Each is a lexicon of "Kind" ("Thrust",
// "Limit" or "Coast"), "Exhaust" (m/s), "Accel" (m/s^2 at its start), "Duration" (s), "DeltaV" (m/s), "StartMass" and
// "EndMass" (kg), "Flow" (kg/s, for a thrust phase), "FullThrust" (N of its engines at full throttle), "Restart"
// (whether its engines can be shut down and started again), "Throttleable" (whether all of its engines can be throttled)
// and "MinThrottle". A "Thrust" phase has constant thrust: full throttle, the lowest throttle, or engines that cannot be
// throttled. A "Limit" phase holds the acceleration limit by throttling; with fixed thrust beside it, its "Exhaust" is the
// average that gives the right mass at the end. A "Coast" has no thrust, while engines wait to start.
// vehicle["WalkSeparated"] is set to whether the walk passed a separation whose engines could be lit later.
// Passed the following
//			vehicle, flightState (lexicons; the state is not changed)
//			accelLimit (scalar, m/s^2, the acceleration that the throttle holds; 0 or less for none)
//			limitStep (scalar, s, the longest step of a phase that holds the limit)
//			spoolMode (scalar, see vehicleEngines)
FUNCTION vehiclePhases {
	PARAMETER vehicle.
	PARAMETER flightState.
	PARAMETER accelLimit.
	PARAMETER limitStep.
	PARAMETER spoolMode IS 1.
	LOCAL copyState IS LEXICON("Clock", flightState["Clock"], "Fuel", flightState["Fuel"]:COPY(), "Lit", flightState["Lit"]:COPY(),
		"StartAt", flightState["StartAt"]:COPY(), "First", flightState["First"], "StageNumber", flightState["StageNumber"],
		"Stagings", flightState["Stagings"], "FirstStaging", flightState["FirstStaging"], "Position", flightState["Position"],
		"Separation", LIST()).
	LOCAL limited IS accelLimit > 0.
	LOCAL phaseList IS LIST().
	LOCAL portionCount IS 0.
	LOCAL burning IS TRUE.
	// The flight is walked in portions that end wherever something changes: a tank running dry, an engine starting, the
	// throttle reaching full or its lowest, or the acceleration limit changing. Throttled portions are short, and are joined.
	UNTIL NOT burning OR portionCount >= 2000 {
		SET portionCount TO portionCount + 1.
		vehicleStaging(vehicle, copyState).
		LOCAL engineSet IS vehicleEngines(vehicle, copyState, 0, FALSE, spoolMode).
		LOCAL startMass IS vehicleMass(vehicle, copyState).
		LOCAL wanted IS 1E9.
		IF limited SET wanted TO vehicleThrottleWanted(engineSet, startMass, accelLimit, 1).
		LOCAL lowest IS engineSet["LowestThrottle"].
		LOCAL throttleSetting IS MAX(lowest, MIN(1, wanted)).
		LOCAL thrustNow IS engineSet["FixedThrust"] + throttleSetting * engineSet["VariableThrust"].
		IF thrustNow <= 0 {
			IF engineSet["Pending"] {
				LOCAL coastTime IS engineSet["PendingUntil"] - copyState["Clock"].
				phaseList:ADD(LEXICON("Kind", "Coast", "Exhaust", 0, "Accel", 0, "Duration", coastTime, "DeltaV", 0,
					"StartMass", startMass, "EndMass", startMass, "Flow", 0, "FullThrust", 0, "Restart", TRUE,
					"Throttleable", TRUE, "MinThrottle", 0)).
				SET copyState["Clock"] TO engineSet["PendingUntil"].
			} ELSE SET burning TO FALSE.
		} ELSE {
			// whether the throttle is holding the limit. If not, the thrust is constant
			LOCAL holding IS limited AND engineSet["VariableThrust"] > 0 AND wanted < 1 AND wanted >= lowest.
			LOCAL flowNow IS engineSet["FixedFlow"] + throttleSetting * engineSet["VariableFlow"].
			LOCAL portionTime IS 100000.
			IF engineSet["Pending"] SET portionTime TO engineSet["PendingUntil"] - copyState["Clock"].
			IF holding {
				// down to the mass where the lowest throttle gives the limit (a little past it, so that the next portion
				// sees it), with the throttle for the mass in the middle of the portion
				LOCAL floorMass IS (engineSet["FixedThrust"] + lowest * engineSet["VariableThrust"]) / accelLimit * 0.99999.
				SET portionTime TO MIN(portionTime, limitStep).
				SET portionTime TO MIN(portionTime, (startMass - floorMass) / flowNow).
				SET throttleSetting TO vehicleThrottleWanted(engineSet, startMass - flowNow * portionTime / 2, accelLimit, 1).
				SET throttleSetting TO MAX(lowest, MIN(1, throttleSetting)).
				SET flowNow TO engineSet["FixedFlow"] + throttleSetting * engineSet["VariableFlow"].
			} ELSE IF limited AND engineSet["VariableThrust"] > 0 AND wanted >= 1 {
				// full throttle until the acceleration reaches the limit
				LOCAL limitMass IS thrustNow / accelLimit * 0.99999.
				IF startMass > limitMass SET portionTime TO MIN(portionTime, (startMass - limitMass) / flowNow).
			}
			LOCAL drawRate IS vehicleDrawRates(engineSet, throttleSetting).
			FOR tankIndex IN drawRate:KEYS {
				IF drawRate[tankIndex] > 0 SET portionTime TO MIN(portionTime, copyState["Fuel"][tankIndex] / drawRate[tankIndex]).
			}
			SET portionTime TO MAX(portionTime, 0.001).
			LOCAL endMass IS startMass - flowNow * portionTime.
			IF holding {
				LOCAL joined IS FALSE.
				IF phaseList:LENGTH > 0 {
					LOCAL last IS phaseList[phaseList:LENGTH - 1].
					// the same limit, and nothing dropped in between
					IF last["Kind"] = "Limit" AND last["Accel"] = accelLimit AND ABS(last["EndMass"] - startMass) < 1 {
						SET last["Duration"] TO last["Duration"] + portionTime.
						SET last["DeltaV"] TO accelLimit * last["Duration"].
						SET last["EndMass"] TO endMass.
						SET last["Exhaust"] TO last["DeltaV"] / LN(last["StartMass"] / endMass).
						SET last["FullThrust"] TO engineSet["FixedThrust"] + engineSet["VariableThrust"].
						IF NOT engineSet["Restart"] SET last["Restart"] TO FALSE.
						SET joined TO TRUE.
					}
				}
				IF NOT joined phaseList:ADD(LEXICON("Kind", "Limit", "Exhaust", accelLimit * portionTime / LN(startMass / endMass),
					"Accel", accelLimit, "Duration", portionTime, "DeltaV", accelLimit * portionTime,
					"StartMass", startMass, "EndMass", endMass, "Flow", 0,
					"FullThrust", engineSet["FixedThrust"] + engineSet["VariableThrust"], "Restart", engineSet["Restart"],
					"Throttleable", engineSet["FixedThrust"] <= 0, "MinThrottle", lowest)).
			} ELSE {
				LOCAL exhaustSpeed IS thrustNow / flowNow.
				phaseList:ADD(LEXICON("Kind", "Thrust", "Exhaust", exhaustSpeed, "Accel", thrustNow / startMass,
					"Duration", portionTime, "DeltaV", exhaustSpeed * LN(startMass / endMass),
					"StartMass", startMass, "EndMass", endMass, "Flow", flowNow,
					"FullThrust", engineSet["FixedThrust"] + engineSet["VariableThrust"], "Restart", engineSet["Restart"],
					"Throttleable", engineSet["FixedThrust"] <= 0, "MinThrottle", lowest)).
			}
			FOR tankIndex IN drawRate:KEYS SET copyState["Fuel"][tankIndex] TO MAX(0, copyState["Fuel"][tankIndex] - drawRate[tankIndex] * portionTime).
			SET copyState["Clock"] TO copyState["Clock"] + portionTime.
		}
	}
	SET vehicle["WalkSeparated"] TO copyState["Separation"]:LENGTH > 0.
	RETURN phaseList.
}

// The stage list that the burn solver takes (the "stages" option of burnSolveSpec, see burnStageList in librarySolvers.ks) for
// the rest of a burn at full throttle with no acceleration limit, from a flight state: drop tanks, parallel stages and engines
// that light later are all taken into account by the vehicle's staging rules.
// A stage of the list is a stretch of constant thrust: it ends where a tank runs dry or an engine starts. Between two stages
// with no coast the ship keeps burning with no gap (the thrust of the solver's stage is not reset by it), and the mass at the start
// of each is the mass of the whole ship then, which includes what was dropped.
// Passed the following
//			vehicle, flightState (lexicons; the state is not changed). Its engines that are not lit light by the vehicle's staging
//			    rules, after the time that stagingGap gives plus their ignition delay
// Returns a lexicon of
//			"Stages" (list of lexicons of "thrust" (N), "flowRate" (kg/s), "wetMass" (kg), "propellant" (kg), "gap" (s with no
//			    thrust before it, 0 for the first), "throttleable" and "minThrottle")
//			"StartDelay" (s from the state's clock to the first thrust: the staging, the ignition delay and any wait for engines
//			    to start. A caller that already allows for the ignition of the first stage should subtract what it allows for)
//			"Options" (lexicon of "spoolUp" and "spoolDown", s, the longest of the engines that burn, for the options of burnSolveSpec.
//			    The solver models the spool up itself, so the stage list has none of it in it)
FUNCTION vehicleBurnStages {
	PARAMETER vehicle.
	PARAMETER flightState.
	LOCAL phaseList IS vehiclePhases(vehicle, flightState, 0, 5, 0).
	LOCAL stageList IS LIST().
	LOCAL gapTime IS 0.
	LOCAL startDelay IS 0.
	LOCAL spoolUp IS 0.
	LOCAL spoolDown IS 0.
	FOR phase IN phaseList {
		IF phase["Kind"] = "Coast" {
			IF stageList:LENGTH = 0 SET startDelay TO startDelay + phase["Duration"].
			ELSE SET gapTime TO gapTime + phase["Duration"].
		} ELSE IF phase["Kind"] = "Thrust" {
			stageList:ADD(LEXICON("thrust", phase["Exhaust"] * phase["Flow"], "flowRate", phase["Flow"], "wetMass", phase["StartMass"],
				"propellant", phase["Flow"] * phase["Duration"], "gap", gapTime, "throttleable", phase["Throttleable"],
				"minThrottle", phase["MinThrottle"])).
			SET gapTime TO 0.
		}
	}
	// the longest spool times of the engines that burn: those of the clusters that have a tank to draw from in the first state
	FOR cluster IN vehicle["Clusters"] {
		IF cluster["Group"] >= flightState["First"] {
			SET spoolUp TO MAX(spoolUp, cluster["SpoolUp"]).
			SET spoolDown TO MAX(spoolDown, cluster["SpoolDown"]).
		}
	}
	RETURN LEXICON("Stages", stageList, "StartDelay", startDelay, "Options", LEXICON("spoolUp", spoolUp, "spoolDown", spoolDown)).
}

// The vehicle model of the ship as it is now and the stage list of the burn it would make: the one place that Exec and multiPassBurn
// (and the test) build a plan's stages from. The engines that are ignited and have not flamed out count as lit. Needs shipInfo up to date
// (updateShipInfo), and the thrust limiters as they will be for the burn (Exec normalizes them first). Vacuum thrust is used, with no
// acceleration limit, as vehicleBurnStages does.
// Passed the following
//			buildOptions (lexicon, optional, given to vehicleBuild: "Reaction", "Command", "SpoolUp", "SpoolDown", "IgnitionDelay" ...)
//			keepStage (scalar, optional, -1: the stage list goes no further than the stagings numbered above this)
// Returns a lexicon of
//			"Error" ("None", or why there is no stage list: the caller then plans from shipInfo's stages)
//			"Stages", "StartDelay", "Options" (as vehicleBurnStages)
//			"DeltaV" (m/s, what the stage list gives in all, for burnFeasibilityError)
//			"Vehicle" (the vehicle, see the top of this file) and "Notes" (list of texts about the ship that the caller may report)
FUNCTION vehicleBurnPlan {
	PARAMETER buildOptions IS LEXICON().
	PARAMETER keepStage IS -1.
	LOCAL bodyNow IS SHIP:BODY.
	LOCAL environment IS LEXICON("HasAtmosphere", bodyNow:ATM:EXISTS, "SeaPressure", 1, "AtmosphereHeight", 0, "BodyRadius", bodyNow:RADIUS).
	IF bodyNow:ATM:EXISTS {
		SET environment["SeaPressure"] TO bodyNow:ATM:ALTITUDEPRESSURE(0).
		SET environment["AtmosphereHeight"] TO bodyNow:ATM:HEIGHT.
	}
	LOCAL engineList IS LIST().
	LIST ENGINES IN engineList.
	LOCAL litList IS LIST().
	FOR oneEngine IN engineList {
		IF oneEngine:IGNITION AND NOT oneEngine:FLAMEOUT litList:ADD(oneEngine).
	}
	LOCAL vehicle IS vehicleBuild(litList, environment, buildOptions).
	SET vehicle["KeepStage"] TO keepStage.
	LOCAL startState IS vehicleNewState(vehicle, -SHIP:BODY:POSITION, SHIP:VELOCITY:ORBIT, STAGE:NUMBER).
	LOCAL converted IS vehicleBurnStages(vehicle, startState).
	LOCAL totalDeltaV IS 0.
	FOR oneStage IN converted["Stages"] {
		IF oneStage["wetMass"] > oneStage["propellant"] {
			SET totalDeltaV TO totalDeltaV + oneStage["thrust"] / oneStage["flowRate"] * LN(oneStage["wetMass"] / (oneStage["wetMass"] - oneStage["propellant"])).
		}
	}
	LOCAL errorText IS "None".
	IF converted["Stages"]:LENGTH = 0 SET errorText TO "the vehicle model found no stage that can burn".
	RETURN LEXICON("Error", errorText, "Stages", converted["Stages"], "StartDelay", converted["StartDelay"], "Options", converted["Options"],
		"DeltaV", totalDeltaV, "Vehicle", vehicle, "Notes", vehicle["Notes"]).
}
