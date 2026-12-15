ARG IMAGE=containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
FROM $IMAGE

# Contest dataset, pinned to one commit of the official setup repository
ARG DATASET_URL=https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/90f15b90705043aab2cd79092db925acc3604a62/dataset

WORKDIR /home/irisowner/app

COPY --chown=irisowner:irisowner data/SHA256SUMS data/SHA256SUMS
COPY --chown=irisowner:irisowner scripts scripts
RUN sh scripts/fetch-dataset.sh "$DATASET_URL" data

COPY --chown=irisowner:irisowner data/weather data/weather
COPY --chown=irisowner:irisowner data/scenarios data/scenarios
COPY --chown=irisowner:irisowner src src
RUN mkdir -p inbox/weather/archive
COPY --chown=irisowner:irisowner iris.script iris.script
# The site root opens the app (the web server of the image reads this file).
COPY scripts/httpd-local.conf /usr/irissys/httpd/conf/httpd-local.conf
# Passwords come from .env (see .env.example) as build secrets: they are read only during this
# step and never stored in the image history. Both are optional: without them the demo users get
# the public demo password and the admin users a random one (see Setup.Installer Users).
# Fixed memory: by default IRIS takes 25% of the host RAM for its cache,
# which is far more than this dataset needs and hurts small machines.
# BO_DEMO_PUBLIC=1 shows a demo password of your own on the sign-in page (an online demo); not secret.
ARG BO_DEMO_PUBLIC=0
# A hosted deployment (Developer Cloud) hands its variables to the build in a form that is not the
# password; there the passwords are applied at every start instead (Setup.Installer CloudStart).
ARG BO_BUILD_PASSWORDS=0
RUN --mount=type=secret,id=bo_admin_password,required=false,mode=0444 \
    --mount=type=secret,id=bo_demo_password,required=false,mode=0444 \
    sed -i -e 's/^globals=.*/globals=0,0,512,0,0,0/' -e 's/^routines=.*/routines=128/' /usr/irissys/iris.cpf \
 && grep -E '^(globals|routines)=' /usr/irissys/iris.cpf \
 && iris start IRIS \
 && BO_ADMIN_PASSWORD="$(cat /run/secrets/bo_admin_password 2>/dev/null)" BO_DEMO_PASSWORD="$(cat /run/secrets/bo_demo_password 2>/dev/null)" \
    BO_BUILD_PASSWORDS="${BO_BUILD_PASSWORDS:-1}" sh -c 'if [ "$BO_BUILD_PASSWORDS" = 0 ]; then BO_ADMIN_PASSWORD= BO_DEMO_PASSWORD=; fi; export BO_ADMIN_PASSWORD BO_DEMO_PASSWORD; iris session IRIS < iris.script' \
 && iris stop IRIS quietly
