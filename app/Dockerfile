# syntax = docker/dockerfile:1

# Steps for upgrading Ruby version / base image:
# 1. Update the version number in three places:
#      1. Here
#      2. .ruby-version
#      3. Gemfile
# 2. Run `bin/update` and commit changes.
# 3. Update Dockerfile to address any upgrades from the base ruby image.
#      * Update versions of pinned debian packages
#      * Remove manual security upgrades (if any)
# 4. Ensure that docker build pasess:
#      > make release-build OPTS="--tag iv-cbv-payroll:latest"
# 5. Ensure that `wkhtmltopdf` runs:
#      > docker run iv-cbv-payroll:latest bundle exec wkhtmltopdf --version
ARG RUBY_VERSION=3.4.13


##########################################################################################
# BASE: Shared base docker image
##########################################################################################
FROM registry.docker.com/library/ruby:$RUBY_VERSION AS base

# Install RUNTIME-ONLY system dependencies and security patches.
# This layer changes rarely, providing excellent cache reuse in CI.
#
# IMPORTANT: Only runtime libraries here (no -dev packages).
# Build dependencies go in the BUILD stage.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update -qq; \
    apt-get upgrade -y libcurl3t64-gnutls; \
    apt-get install -y --no-install-recommends \
      # Required for wkhtmltopdf (PDF generation)
      libjpeg62-turbo \
      libpng16-16t64 \
      libxrender1 \
      libfontconfig1 \
      libfreetype6 \
      libx11-6 \
      # End wkhtmltopdf dependencies
      libtasn1-6 \
      libgnutls30 \
      liblzma5 \
      libxml2 \
      libxslt1.1 \
      libicu76 \
      libexpat1 \
      libsqlite3-0 \
      libpq5 \
      libgpgme11t64 \
      openssl \
      postgresql-client-17 \
    ; \
    apt-get purge -y --auto-remove \
      linux-libc-dev \
      libc-dev-bin \
      libpq-dev \
      libevent-dev \
      libmariadb-dev \
      libopenexr-dev \
      libwmf-dev \
      libdb5.3-dev \
      dpkg-dev \
      x11proto-dev \
      xtrans-dev \
      imagemagick \
      imagemagick-7.q16 \
      libmagickcore-dev \
      libmagickwand-dev \
    ; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

# Rails app lives here
WORKDIR /rails

# Set production environment
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLER_VERSION='2.4'

# Start the server by default, this can be overwritten at runtime
EXPOSE 3000


##########################################################################################
# BUILD: Throw-away build stage
##########################################################################################
FROM base AS build

# Install BUILD-TIME dependencies needed to compile gems and assets.
# This includes -dev packages with headers/build tools.
# This layer also changes rarely, providing good cache reuse.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update -qq && \
    apt-get install -y --no-install-recommends \
      build-essential \
      git \
      curl \
      pkg-config \
      libc-dev-bin \
      linux-libc-dev \
      libxml2-dev \
      libxslt1-dev \
      libicu-dev \
      icu-devtools \
      libpq-dev \
      libperl5.40 \
      perl \
      perl-base \
      perl-modules-5.40 \
    ; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

ENV NODENV_ROOT /opt/nodenv
ENV PATH "$NODENV_ROOT/bin:$PATH"
COPY .node-version .
RUN git clone https://github.com/nodenv/nodenv.git "${NODENV_ROOT}" && \
    mkdir -p "${NODENV_ROOT}/plugins" && \
    git clone https://github.com/nodenv/node-build.git "${NODENV_ROOT}/plugins/node-build" && \
    nodenv install "$(cat .node-version)" -v && \
    nodenv global "$(cat .node-version)"
ENV PATH "$NODENV_ROOT/shims:$PATH"

# Copy application code
COPY . .

# chromium is not available for arm64, this could be problematic when developing locally on an arm64 machine
# and running tests that require puppeteer.
# Set default value for PUPPETEER_SKIP_CHROMIUM_DOWNLOAD
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true

# Detect architecture and skip the installation of chromium if the architecture is arm64
# see https://github.com/puppeteer/puppeteer/issues/7740#issuecomment-1016083451
RUN if [ "$(uname -m)" = "arm64" ]; then \
      export PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=false; \
    fi

RUN PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=$PUPPETEER_SKIP_CHROMIUM_DOWNLOAD npm install

##########################################################################################
# DEV: Used for development and test
##########################################################################################
FROM build AS dev

ENV RAILS_ENV="development"

# Set the tmp dir to the writeable tmp volume
ENV TMPDIR="/rails/tmp"

# Install packages needed for development
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      postgresql-client-17 \
      graphviz \
      # System gpgme for the gpgme gem (see RUBY_GPGME_USE_SYSTEM_LIBRARIES below)
      libgpgme-dev \
      # bin/moto_sqs_queues.sh creates the local SQS queues with the AWS CLI
      awscli \
    ; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

# Build the gpgme gem against the system library instead of compiling its
# bundled libgpg-error, whose configure script can't detect arm64 Linux (Docker
# on Apple Silicon Macs) and fails with "cannot guess build type".
ENV RUBY_GPGME_USE_SYSTEM_LIBRARIES=1

RUN gem install bundler --no-document -v ${BUNDLER_VERSION} && \
    bundle config set --local without production && \
    bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

CMD ["./bin/dev"]

##########################################################################################
# RELEASE-BUILD: Throw-away build stage for RELEASE
##########################################################################################
FROM build AS release-build

RUN bundle config set --local without development test && \
    bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

# Precompile bootsnap code for faster boot times
RUN bundle exec bootsnap precompile --gemfile app/ lib/

# Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

##########################################################################################
# RELEASE: Used for production
##########################################################################################
FROM base AS release

WORKDIR /rails

# Copy the entrypoint script
# See - https://www.docker.com/blog/docker-best-practices-choosing-between-run-cmd-and-entrypoint/
COPY .docker/entrypoints/rails.sh /usr/bin/
RUN chmod +x /usr/bin/rails.sh

# Set the tmp dir to the writeable tmp volume
ENV TMPDIR="/rails/tmp"
ENV GNUPGHOME="/rails/tmp"
ENV PIDFILE="/rails/tmp/pids/server.pid"

# Remove unneeded stdlib gems if present. Uninstall executibles, all versions, ignore if not installed
RUN gem uninstall -x -aIx debug || true && \
    gem uninstall -x -aIx rss || true && \
    gem uninstall -x -aIx rexml || true && \
    gem uninstall -x -aIx net-imap || true

# Install custom db migrate script
COPY bin/db-migrate /usr/bin/

# Copy built artifacts: gems, application, binary dependencies
COPY --from=release-build /usr/local/bundle /usr/local/bundle
COPY --from=release-build /rails /rails

# Clean up any unused gems (no need to reinstall, artifacts already copied)
RUN bundle clean --force

# Remove node_modules from the release image — assets are already precompiled
RUN rm -rf /rails/node_modules

# Ensure all necessary directories exist
RUN mkdir -p /rails/tmp/pids /rails/log /rails/db

# Create volume for /rails/tmp
VOLUME /rails/tmp

# Run and own only the runtime files as a non-root user for security
RUN useradd rails --create-home --shell /bin/bash --home /rails

# Set permissions and ownership for the runtime files
RUN chown -R rails:rails /rails/tmp /rails/log /rails/db /usr/local/bundle

# Switch to non-root user
USER rails:rails

# Invoke the entrypoint script, passing it the rails server command
ENTRYPOINT ["rails.sh"]
CMD ["bin/rails", "server", "-b", "0.0.0.0"]
