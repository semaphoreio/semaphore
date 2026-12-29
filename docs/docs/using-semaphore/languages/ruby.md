---
title: Ruby
description: Ruby Guide
sidebar_position: 3
---

# Ruby







This guide will help build Ruby projects on Semaphore.

## Overview

Semaphore Cloud Linux and macOS VM images come with Ruby preinstalled. The installed versions
depend on the image. For example, see the [Ruby versions on Ubuntu 24.04](../../reference/os-ubuntu-images/ubuntu-2404-image#ruby).

## How to select Ruby versions {#switch}

After checkout, `rbenv` reads your project's `.ruby-version` file and selects that version if
it's already installed. To see which versions are installed in the job, run `rbenv versions`.

If you need an exact patch version, such as a security release that isn't on the image yet, use
[`sem-version`](../../reference/toolbox#sem-version). It uses the version you pass as an argument.
To keep `.ruby-version` as the single source of truth for local development and CI, pass the
file's contents after checkout:

```shell
checkout
sem-version ruby "$(cat .ruby-version)"
ruby --version
```

If the requested version isn't installed, `sem-version` downloads a prebuilt Ruby package when
one is available for the job's OS and architecture. Otherwise, it tries to compile Ruby from
source using `ruby-build`. Installation adds time to the job, especially when it compiles
from source. Use a full version in `.ruby-version` to select a specific patch release.

If you pass a version that differs from `.ruby-version`, add `-f` to make that version take
precedence in the current shell. Without `-f`, `sem-version` sets the `rbenv` global version,
which the project file overrides.

### Using Docker containers {#containers}

In [Docker environments](../pipelines#docker-environments), use an image that includes the Ruby
version you need. You can use a [prebuilt Ruby image](../containers/container-registry#ruby) or
build your own using the [Semaphore Dockerfiles](https://github.com/semaphoreci/docker-images).

On [self-hosted agents](../self-hosted), install Ruby on the agent or include it in the job image.
`sem-version` is unavailable in Docker environments and on self-hosted agents.

## How to cache Gems {#caching}

To cache downloaded Gems, you must download them to the `vendor/bundle` folder relative to the current directory.

So, the first job on the pipeline should contain the following commands:

```shell
checkout
cache restore
bundle install --deployment --path vendor/bundle
cache store
```

All successive jobs can reuse Gems from the cache with:

```shell
checkout
cache restore
bundle install --deployment --path vendor/bundle
```

## How to set up test reports {#test-results}

This section explains how to set up [test reports](../../using-semaphore/tests/test-reports) (and flaky tests) for Ruby and RSpec.

<Steps>

1. Install the `rspec_junit_formatter` Gem in your project. Add the following line to Gemfile

    ```ruby
    gem "rspec_junit_formatter", :group => [:test]
    ```

2. Install the dependencies

    ```shell
    bundle install
    ```

3. Configure RSpec to use the Gem. This can be achieved in two ways:

    - Extending `.rspec` file configuration like this:

        ```text
        --format RspecJunitFormatter
        --out junit.xml
        --format documentation
        ```

    - Or, changing the `rspec` invocation

        ```shell
        bundle exec rspec --format RspecJunitFormatter --out junit.xml --format documentation
        ```

4. Follow Step 3 for every job in your pipeline that executes tests
5. Create an [after_pipeline job](../../using-semaphore/pipelines#after-pipeline-job) with the following command:

    ```shell
    test-results publish junit.xml
    ```

</Steps>

<details>
<summary>Example pipeline definition</summary>
<div>

```yaml title="Using test reports on Ruby"
- name: Tests
  task:
    prologue:
      commands:
        - checkout
        - cache restore
        - bundle install --deployment --path vendor/bundle
        - cache store

    job:
      name: "Tests"
      commands:
        - checkout
        - cache restore
        - bundle install --deployment --path vendor/bundle
        # Or bundle exec rspec if using .rspec configuration file
        - bundle exec rspec --format RspecJunitFormatter --out junit.xml --format documentation

    epilogue:
      always:
        commands:
          - test-results publish junit.xml
```

</div>
</details>

## How to parallelize tests

You can run RSpec and Cucumber tests in parallel automatically using [job parallelism](../../using-semaphore/jobs#job-parallelism).

For RSpec, follow these steps:

<Steps>

1. Enable job parallelism
2. Change your test command in the CI to:

    ```shell
    gem install semaphore_test_boosters
    rspec_booster --job $SEMAPHORE_JOB_INDEX/$SEMAPHORE_JOB_COUNT
    ```

</Steps>

On Cucumber, we use `cucumber_booster` instead:

<Steps>

1. Enable job parallelism
2. Change your test command in the CI to:

    ```shell
    gem install semaphore_test_boosters
    cucumber_booster --job $SEMAPHORE_JOB_INDEX/$SEMAPHORE_JOB_COUNT
    ```

</Steps>
