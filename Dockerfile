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
# Passwords come from .env (see .env.example) as build secrets: they are read only during this
# step and never stored in the image or its history. The installer refuses to build without them.
# Fixed memory: by default IRIS takes 25% of the host RAM for its cache,
# which is far more than this dataset needs and hurts small machines.
RUN --mount=type=secret,id=bo_admin_password,required=true,mode=0444 \
    --mount=type=secret,id=bo_demo_password,required=true,mode=0444 \
    sed -i -e 's/^globals=.*/globals=0,0,512,0,0,0/' -e 's/^routines=.*/routines=128/' /usr/irissys/iris.cpf \
 && grep -E '^(globals|routines)=' /usr/irissys/iris.cpf \
 && iris start IRIS \
 && BO_ADMIN_PASSWORD="$(cat /run/secrets/bo_admin_password)" BO_DEMO_PASSWORD="$(cat /run/secrets/bo_demo_password)" iris session IRIS < iris.script \
 && iris stop IRIS quietly
