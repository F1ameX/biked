.PHONY: configure up down test integration ios-test ml-test model local fit-setup demo
configure:
	./scripts/configure.sh
up:
	docker compose up --build -d
down:
	docker compose down
test:
	go test ./...
	$(MAKE) ml-test
integration:
	./scripts/integration.sh
ios-test:
	swift test --package-path ios
ml-test:
	python3 -m unittest discover -s ml/bikefitting
model:
	mkdir -p .ml-models
	curl -fL --retry 2 -o .ml-models/yolo11n-pose.pt.tmp https://github.com/ultralytics/assets/releases/download/v8.3.0/yolo11n-pose.pt
	shasum -a 256 -c infrastructure/model.sha256
	mv .ml-models/yolo11n-pose.pt.tmp .ml-models/yolo11n-pose.pt

local:
	./scripts/run-local.sh

demo:
	python3 scripts/demo.py

fit-setup:
	test -s .ml-models/yolo11n-pose.pt || $(MAKE) model
	command -v llama-server >/dev/null || brew install llama.cpp
	uv venv --allow-existing --python 3.12 .ml-models/venv
	uv pip install --python .ml-models/venv/bin/python -r ml/bikefitting/requirements.txt
	./scripts/fetch-fit-llm.sh
