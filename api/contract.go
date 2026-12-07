package api

import (
	_ "embed"
	"github.com/getkin/kin-openapi/openapi3"
)

//go:embed biked-openapi.json
var source []byte

// Contract retains the review attachment on disk and applies the Figma decision to the live API.
func Contract() (*openapi3.T, error) {
	doc, err := openapi3.NewLoader().LoadFromData(source)
	if err != nil {
		return nil, err
	}
	// An empty biography clears it. An omitted field leaves it unchanged.
	for _, schema := range []string{"Profile", "ProfileEdit"} {
		doc.Components.Schemas[schema].Value.Properties["bio"].Value.MinLength = 0
	}
	fit := doc.Components.Schemas["FitInput"].Value
	video := fit.Properties["side_video_id"]
	delete(fit.Properties, "second_video_id")
	delete(fit.Properties, "second_view")
	fit.Properties["front_video_id"] = video
	fit.Properties["rear_video_id"] = video
	fit.Required = []string{"client_id", "side_video_id", "front_video_id", "rear_video_id", "height_cm", "bike_model"}
	doc.Paths.Find("/bike-fit/sessions").Post.Summary = "Запустить анализ по видео сбоку, спереди и сзади"
	doc.Paths.Find("/bike-fit/sessions").Post.Description = "Три различных подтверждённых видео владельца, рост и модель велосипеда."
	// These owner-specific collections and user discovery are present in the screen designs.
	for _, list := range []struct{ path, id, title, schema string }{
		{"/users", "findUsers", "Найти велосипедиста", "Member"},
		{"/me/followers", "myFollowers", "Подписчики", "Member"},
		{"/me/following", "myFollowing", "Подписки", "Member"},
		{"/me/posts", "myPosts", "Публикации профиля", "Post"},
		{"/me/challenges", "myChallenges", "Испытания профиля", "Challenge"},
		{"/me/events", "myEvents", "Выезды профиля", "Event"},
	} {
		item := doc.Components.Schemas[list.schema]
		collection := openapi3.NewObjectSchema()
		collection.Properties["items"] = &openapi3.SchemaRef{Value: openapi3.NewArraySchema()}
		collection.Properties["items"].Value.Items = item
		collection.Required = []string{"items"}
		collection.Properties["next_cursor"] = &openapi3.SchemaRef{Value: openapi3.NewStringSchema()}
		op := openapi3.NewOperation()
		op.OperationID = list.id
		op.Summary = list.title
		op.Parameters = append(op.Parameters, doc.Paths.Find("/posts").Get.Parameters...)
		if list.path == "/users" {
			op.Parameters = append(op.Parameters, &openapi3.ParameterRef{Value: openapi3.NewQueryParameter("q").WithSchema(openapi3.NewStringSchema())})
		}
		op.Responses = openapi3.NewResponses()
		op.Responses.Set("200", &openapi3.ResponseRef{Value: openapi3.NewResponse().WithDescription("OK").WithJSONSchema(collection)})
		doc.Paths.Set(list.path, &openapi3.PathItem{Get: op})
	}
	for _, name := range []string{"followed", "moderator"} {
		doc.Components.Schemas["Profile"].Value.Properties[name] = &openapi3.SchemaRef{Value: openapi3.NewBoolSchema()}
	}
	return doc, nil
}
