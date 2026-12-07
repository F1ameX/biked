package main

func (r request) dispatch() (any, int, error) {
	var v any
	var e error
	n := 200
	switch r.op {
	case "myEvents", "myPosts", "myChallenges", "myFollowers", "myFollowing", "findUsers":
		v, e = r.profileCollections()
	case "getMe", "patchMe", "getUsersById", "getMeStats", "getMeHistory":
		v, e = r.profile()
		n = 200
	case "putUsersByIdFollow", "deleteUsersByIdFollow":
		v, e = r.profile()
		n = 204
	case "getRoutes", "getPlaces", "postRoutesPreview", "getRoutesById", "putRoutesById":
		v, e = r.routes()
		n = 200
	case "postRoutes", "postRoutesByIdCopies":
		v, e = r.routes()
		n = 201
	case "deleteRoutesById", "putMeSavedRoutesById", "deleteMeSavedRoutesById":
		v, e = r.routes()
		n = 204
	case "postRides":
		v, e = r.storeRide()
		n = 201
	case "getRidesById":
		v, e = r.one(rideView, r.user, r.id)
		n = 200
	case "getPosts", "getPostsById", "getPostsByIdComments":
		v, e = r.posts()
		n = 200
	case "postPosts", "postPostsByIdComments":
		v, e = r.posts()
		n = 201
	case "putPostsByIdLike", "deletePostsByIdLike":
		v, e = r.posts()
		n = 204
	case "getChallenges", "getMeGoals", "getMeAchievements", "getRankings":
		v, e = r.challenges()
		n = 200
	case "putChallengesByIdMembership":
		v, e = r.challenges()
		n = 204
	case "postMeGoals":
		v, e = r.challenges()
		n = 201
	case "getEvents", "getEventsById", "getEventsByIdParticipants":
		v, e = r.events()
		n = 200
	case "postEvents":
		v, e = r.events()
		n = 201
	case "putEventsByIdMembership", "deleteEventsByIdMembership":
		v, e = r.events()
		n = 204
	case "getListings", "getListingsById", "putListingsById":
		v, e = r.listings()
		n = 200
	case "postListings":
		v, e = r.listings()
		n = 201
	case "putListingsByIdDialog", "getChats", "postChats", "getChatsByIdMessages":
		v, e = r.chats()
		n = 200
	case "deleteMeChatsById":
		v, e = r.chats()
		n = 204
	case "postChatsByIdMessages":
		v, e = r.chats()
		n = 201
	case "postUploads":
		v, e = r.media()
		n = 201
	case "putUploadsByIdCompletion", "getMediaByIdAccess":
		v, e = r.media()
		n = 200
	case "postBikeFitSessions":
		v, e = r.fit()
		n = 202
	case "getBikeFitSessions", "getBikeFitSessionsById":
		v, e = r.fit()
		n = 200
	case "getMeNotifications", "getMeNotificationPreferences", "putMeNotificationPreferences":
		v, e = r.settings()
		n = 200
	case "putMePushDevicesById":
		v, e = r.settings()
		n = 204
	case "postReports":
		v, e = r.moderation()
		n = 201
	case "getModerationReports", "putModerationReportsByIdDecision":
		v, e = r.moderation()
		n = 200
	default:
		return nil, 404, problem{404, "UNKNOWN_OPERATION"}
	}
	return v, n, e
}
