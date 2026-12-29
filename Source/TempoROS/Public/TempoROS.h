// Copyright Tempo Simulation, LLC. All Rights Reserved

#pragma once

#include "CoreMinimal.h"
#include "Modules/ModuleManager.h"

TEMPOROS_API DECLARE_LOG_CATEGORY_EXTERN(LogTempoROS, Log, All);

enum class EROSDiscoveryRange : uint8;

class TEMPOROS_API FTempoROSModule : public IModuleInterface
{
public:
	virtual void StartupModule() override;
	virtual void ShutdownModule() override;

	// Whether there is a valid ROS context. When false no ROS object may be created or spun. Callers
	// must check this (or the result of UTempoROSNode::Create) rather than relying on rclcpp to throw,
	// since an escaping rclcpp exception takes down the process. Never throws: false (with one Error
	// log) when rclcpp::init failed or rclcpp::ok() throws.
	static bool IsROSInitialized();

	// The value InitROS gives ROS_AUTOMATIC_DISCOVERY_RANGE for a discovery range: LOCALHOST (this machine only) or SUBNET.
	static const TCHAR* DiscoveryRangeEnvValue(EROSDiscoveryRange Range);

	// Set the environment variables rcl reads for discovery, as InitROS does before rclcpp::init. StaticPeers is what the
	// user gave ROS_STATIC_PEERS: Subnet keeps it, Localhost empties it and logs one line when there was something in it.
	static void SetDiscoveryEnvironment(EROSDiscoveryRange Range, const FString& StaticPeers);

private:
	void InitROS();
	void ShutdownROS();
};
