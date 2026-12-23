ABCDESKTOP_LATEST_RELEASE ?= 4.4


all: version docs

version:
	$(shell ./mkversion.sh)

install:
	pip3 install -r requirements.txt

build-mkdocs:
	export ABCDESKTOP_LATEST_RELEASE=$(ABCDESKTOP_LATEST_RELEASE); \
	envsubst < opsdocs/mkdocs.yml.template > opsdocs/mkdocs.yml


docs: build-mkdocs
	# $(MAKE) -C api/oc.user.18.04 docs
	# cp api/oc.user.18.04/composer/node/spawner-service/spawner-service.md opsdocs/docs/services
	# cp api/oc.user.18.04/composer/node/file-service/file-service.md opsdocs/docs/services

	# only to build md
	# comment take too long time use cache
	# $(MAKE) -C oc.apps docs
	# cp oc.apps/*.md opsdocs/docs/applications
	# ls -la opsdocs/docs/applications
	# mkdir -p opsdocs/docs/applications/icons
	# cp oc.apps/icons/* opsdocs/docs/applications/icons
     
        # read release.md from abcdesktopio/conf repo
        # cat file to opsdocs/docs/faq/release.md
	# echo "\n## Kubernetes supported versions\n" >> opsdocs/docs/faq/release.md
	# echo "\n - Selenium tests results conf/tests/conf-{{ abcdesktop.latest_release }}.test.js \n" >> opsdocs/docs/faq/release.md
	git clone https://github.com/abcdesktopio/conf opsdocs/docs/faq/conf
	mkdir -p opsdocs/docs/faq/test-results-screenshot
	mv opsdocs/docs/faq/conf/img opsdocs/docs/faq/test-results-screenshot
	rm -rf opsdocs/docs/faq/conf
	curl -sL https://raw.githubusercontent.com/abcdesktopio/conf/refs/heads/main/test-results.md >> opsdocs/docs/faq/release.md
	curl -sL https://raw.githubusercontent.com/abcdesktopio/conf/refs/heads/main/test-results-screenshot.md -o opsdocs/docs/faq/test-results-screenshot.md
	mkdocs build -f opsdocs/mkdocs.yml

serve: build-mkdocs
	export ABCDESKTOP_LATEST_RELEASE=4.4
	mkdocs serve -a 0.0.0.0:8080 -f opsdocs/mkdocs.yml.template
