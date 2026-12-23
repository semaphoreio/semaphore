---
description: Access your BitBucket repositories
---

# Connect Bitbucket

BitBucket users need to provide access to Semaphore so it can read their repositories.

## Overview {#overview}

You can connect your Bitbucket account to Semaphore in two ways:

- By signing in with BitBucket when creating a new Semaphore account
- By granting access to BitBucket in an existing Semaphore account

## Bitbucket SSH hostnames

Semaphore supports both Bitbucket SSH repository URL formats:

- `git@bitbucket.org:<workspace>/<repo>.git`
- `git@ssh.bitbucket.org:<workspace>/<repo>.git`

### Hosted agents

No action is required for existing projects using `bitbucket.org`. Hosted jobs already reach Bitbucket's new SSH host through the existing repository URL. If you prefer to use `ssh.bitbucket.org`, you can optionally update the repository URL under 

**Project Settings → Repository**.

When you change the URL, Semaphore recreates the project's webhook and deploy key on the same repository. If pushes stop triggering builds after the change, regenerate the webhook from the same settings page.

### Self-hosted agents

Self-hosted agents require Semaphore Toolbox v1.49.0 or later on the agent hosts to route `git@bitbucket.org:` to the new SSH host.

If your project uses the `git@ssh.bitbucket.org:` URL format, you also need to add `ssh.bitbucket.org` to the agent user's `known_hosts` file, verifying the host keys against those published by Bitbucket.

## How to sign up using BitBucket {#sign-bb}

If you are creating a new Semaphore account, you can sign in with BitBucket to create the connection automatically.

Follow these steps to create a Semaphore account using BitBucket:

<Steps>

1. Log in to your BitBucket account
2. Navigate to the [Semaphore login page](https://semaphore.io/login)
3. Select **Log in with BitBucket**
4. Grant access to the Semaphore [OAuth App](https://support.atlassian.com/bitbucket-cloud/docs/use-oauth-on-bitbucket-cloud/) in BitBucket
5. Finish the Semaphore setup

</Steps>

## How to connect existing accounts to BitBucket {#grant-bb}

If you already have a Semaphore account, you can connect it with your BitBucket account. To do that, follow these steps:

<Steps>

1. Log in to your existing Semaphore account
2. Go to your [Semaphore account page](https://me.semaphore.io/account)
3. Under the **Repository**, click on the Grant access link next to Bitbucket.
    ![Grant access to BitBucket](./img/grant-bb.jpg)
4. Grant access to the Semaphore OAuth App

</Steps>

## How to disconnect a BitBucket account {#disconnect-bb}

Disconnecting a BitBucket account removes Semaphore access to your repositories.

To disconnect Semaphore from BitBucket:

<Steps>

1. Log in your BitBucket account
2. Go to the [Application authorization page](https://bitbucket.org/account/settings/app-authorizations/)
3. Click on **Revoke** next to Semaphore 2.0
    ![Revoke access to Semaphore](./img/revoke-bb.jpg)

</Steps>

## Troubleshooting guide

If your repositories aren't showing in Semaphore or changes are not triggering new workflows, check the connection between BitBucket and Semaphore.

<Steps>

1. Navigate to your [Semaphore account](https://me.semaphore.io/account)
2. Read the status next to BitBucket
    ![Connection status green](./img/account-gh-bb-access.jpg)
3. If the status is disconnected, click on **Grant**

</Steps>

Your Bitbucket profile connection on this page can be in one of these states:

- **Not Connected**: your account is not connected. Next time you attempt to log in, you will need to grant access to Semaphore again.
- **Connected**: can connect both private and public repositories via OAuth. 

You can check and change the permissions of your OAuth App connection on the [BitBucket authorization page](https://bitbucket.org/account/settings/app-authorizations/).

### Verify deploy key health {#deploy-key}

Semaphore generates a [deploy key](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/managing-deploy-keys) when a [project](./projects) is created. This means there is a deploy key per repository connected to Semaphore.

When a deploy key is broken or invalid, Semaphore shows the following error message:

```text
git@github.com: Permission denied (publickey).
fatal: Could not read from remote repository.
```

To verify the status of a deploy key:

<Steps>

1. Open your [project settings](./projects#settings)
2. If there isn't a green check next to **Deploy Key**, the key is invalid
    ![Checking the status of the deploy key](./img/deploy-key-bb.jpg)

</Steps>

To deploy a new key, click on **Regenerate**.

:::info

A deploy key can be invalidated if:

- it was manually removed from the repository
- OAuth permissions were revoked
- the repository's original owner no longer has access to it

:::

### Verify webhook health {#webhook}

Semaphore uses a webhook to detect changes in your repository. When the webhook is broken, Semaphore can't trigger new workflows.

To verify the status of a webhook:


<Steps>

1. Open your [project settings](./projects#settings)
2. If there isn't a green check next to **Deploy Key**, the key is invalid
    ![Checking the status of the deploy key](./img/webhook-bb.jpg)

</Steps>

To fix the broken webhook, click on **Regenerate**. This should generate a new webhook and repair the connection between Semaphore and GitHub.

### Reconnecting moved or renamed projects

Certain actions in GitHub can change the repository URL associated with your Semaphore project, such as:

- Moving the repository to a different location
- Renaming the repository
- Renaming the GitHub user account
- Renaming the GitHub organization

#### Scenario 1: Repository moved or renamed

If the repository URL changes due to a move or rename, no manual action is required in Semaphore.

Once the change is made on GitHub, simply push a commit from the updated repository. Semaphore will automatically detect the new repository URL and update the connection with the project.

#### Scenario 2: Switching a project to a different repository

If you want to connect your project to a different repository (e.g., switching to a fork), you can update the repository URL manually.
To change the repository associated with a project:

1. Open your Project Settings
1. Navigate to Repository
1. Enter the new repository URL
1. Click Change

<img width="1774" height="1166" alt="image" src="https://github.com/user-attachments/assets/9ea3a849-17dc-4895-afb9-7c539226b92c" />

After changing the repository URL, verify that the **deploy key** and **webhook** are still correctly configured.

## See also

- [Projects](./projects)
- [Getting Started Guide](../getting-started/quickstart)
- [Semaphore Organizations](./organizations)
- [How to connect with GitHub](./connect-github)
