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
	fit := doc.Components.Schemas["FitInput"].Value
	video := fit.Properties["side_video_id"]
	delete(fit.Properties, "second_video_id")
	delete(fit.Properties, "second_view")
	fit.Properties["front_video_id"] = video
	fit.Properties["rear_video_id"] = video
	fit.Required = []string{"client_id", "side_video_id", "front_video_id", "rear_video_id", "height_cm", "bike_model"}
	doc.Paths.Find("/bike-fit/sessions").Post.Summary = "Запустить анализ по видео сбоку, спереди и сзади"
	doc.Paths.Find("/bike-fit/sessions").Post.Description = "Три различных подтверждённых видео владельца, рост и модель велосипеда."
	return doc, nil
}
