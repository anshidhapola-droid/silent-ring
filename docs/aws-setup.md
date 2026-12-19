# AWS setup (console checklist)

This covers tasks **T2.3** (secrets) and **T3.11** (all other resources). Everything is created by hand in the AWS console, in this order. There's no IaC. Names and settings come from `docs/design.md` §4.1–§4.2; use them exactly.

**Region: Asia Pacific (Sydney) `ap-southeast-2`.** Check the region selector at the top right on every console page. A resource created in the wrong region is invisible to the others.

| # | Step | Creates |
|---|------|---------|
| 1 | SSM parameters | `/silent-ring/fcm-service-account`, `/silent-ring/device-key`, `/silent-ring/app-key` |
| 2 | DynamoDB table | `silent-ring` |
| 3 | IAM roles | `silent-ring-{authorizer,ring,devices,rings,ack}-role` |
| 4 | Lambda functions | `silent-ring-{authorizer,ring,devices,rings,ack}` |
| 5 | Console tests | — |
| 6 | Access-log group | `/aws/apigateway/silent-ring-api` |
| 7 | HTTP API | `silent-ring-api`, authorizer `silent-ring-key-authorizer`, 5 routes |
| 8 | Smoke test | — |

---

## 0. Before you start

- [ ] Firebase is done (T2.1), and you have `fcm-service-account.json`.
- [ ] Sign in to the AWS console. Select **Asia Pacific (Sydney) ap-southeast-2**.
- [ ] Note your **12-digit account ID**: click your account name at the top right and copy it **without hyphens**. In the policy JSON below, replace every `<ACCOUNT_ID>` with it.
- [ ] Have [backend/src/lambda_function.py](../backend/src/lambda_function.py) ready. This one file is the code for all five functions. Each function keeps the default handler, `lambda_function.lambda_handler`, which works out from each request which part of the code to run.

## 1. SSM parameters (T2.3)

### 1a. Generate the two API keys

In PowerShell, run this **twice** and keep both outputs (64 hex characters each):

```powershell
py -3.13 -c "import secrets; print(secrets.token_hex(32))"
```

- The first output is the **device key** (goes into the ESP32's `config.h`).
- The second is the **app key** (goes into the app build's `--dart-define=APP_KEY=...`).
- The two **must differ**. The authorizer rejects both if they're the same.
- Keep them in a password manager, not in a file inside the repo.

### 1b. Create the parameters

**Systems Manager → Parameter Store → Create parameter**, three times:

| Name | Tier | Type | KMS key | Value |
|------|------|------|---------|-------|
| `/silent-ring/fcm-service-account` | Standard | SecureString | My current account, `alias/aws/ssm` (default) | The **entire contents** of `fcm-service-account.json`. Open it in a text editor, select all, copy, paste. |
| `/silent-ring/device-key` | Standard | SecureString | `alias/aws/ssm` | The device key |
| `/silent-ring/app-key` | Standard | SecureString | `alias/aws/ssm` | The app key |

Leave *Description*, *Data type* (`text`) and *Tags* at their defaults.

**Check:** open each parameter, click **Show decrypted value**, and confirm the contents. The service-account value should start with `{` and end with `}`.

After this, move `fcm-service-account.json` into a password manager or delete it. SSM is now the source of truth.

## 2. DynamoDB table

**DynamoDB → Tables → Create table**

| Setting | Value |
|---------|-------|
| Table name | `silent-ring` |
| Partition key | `pk`, type **String** |
| Sort key | `sk`, type **String** |
| Table settings | **Customize settings** |
| Table class | DynamoDB Standard |
| Read/write capacity settings | **On-demand** |
| Secondary indexes | none |
| Encryption | Owned by Amazon DynamoDB (default) |
| Deletion protection | **On** |

Click **Create table** and wait until the status is *Active*. Then open the table and set:

- [ ] **Additional settings → Time to Live (TTL) → Turn on.** TTL attribute name: `expiresAt`. Rings expire after 90 days (FR-32).
- [ ] **Backups → Point-in-time recovery (PITR) → Edit → Turn on** (the default 35-day period is fine).

## 3. IAM roles (one per function)

For **each** of the five rows below:

1. **IAM → Roles → Create role.**
2. Trusted entity type: **AWS service**. Use case: **Lambda**. Click **Next**.
3. Permissions: search for and tick **`AWSLambdaBasicExecutionRole`** (CloudWatch Logs only). Click **Next**.
4. Role name: from the table below. Click **Create role**.
5. Open the role → **Add permissions → Create inline policy → JSON**. Delete the sample, paste the policy for that role (replacing `<ACCOUNT_ID>`), and click **Next**.
6. Policy name: from the table below. Click **Create policy**.

| Role name | Inline policy name | Policy |
|-----------|--------------------|--------|
| `silent-ring-authorizer-role` | `silent-ring-authorizer-policy` | 3a |
| `silent-ring-ring-role` | `silent-ring-ring-policy` | 3b |
| `silent-ring-devices-role` | `silent-ring-devices-policy` | 3c |
| `silent-ring-rings-role` | `silent-ring-rings-policy` | 3d |
| `silent-ring-ack-role` | `silent-ring-ack-policy` | 3e |

The `kms:Decrypt` statements are limited to calls made through SSM in this region. That's enough for the AWS-managed `aws/ssm` key.

### 3a. `silent-ring-authorizer-policy`

Reads the two API keys only.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadApiKeys",
      "Effect": "Allow",
      "Action": "ssm:GetParameter",
      "Resource": [
        "arn:aws:ssm:ap-southeast-2:<ACCOUNT_ID>:parameter/silent-ring/device-key",
        "arn:aws:ssm:ap-southeast-2:<ACCOUNT_ID>:parameter/silent-ring/app-key"
      ]
    },
    {
      "Sid": "DecryptViaSsm",
      "Effect": "Allow",
      "Action": "kms:Decrypt",
      "Resource": "arn:aws:kms:ap-southeast-2:<ACCOUNT_ID>:key/*",
      "Condition": { "StringEquals": { "kms:ViaService": "ssm.ap-southeast-2.amazonaws.com" } }
    }
  ]
}
```

### 3b. `silent-ring-ring-policy`

Dedupe lock and ring (`PutItem`), device list (`Query`), pruning dead tokens (`DeleteItem`), and the FCM service account.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "Table",
      "Effect": "Allow",
      "Action": ["dynamodb:PutItem", "dynamodb:Query", "dynamodb:DeleteItem"],
      "Resource": "arn:aws:dynamodb:ap-southeast-2:<ACCOUNT_ID>:table/silent-ring"
    },
    {
      "Sid": "ReadFcmServiceAccount",
      "Effect": "Allow",
      "Action": "ssm:GetParameter",
      "Resource": "arn:aws:ssm:ap-southeast-2:<ACCOUNT_ID>:parameter/silent-ring/fcm-service-account"
    },
    {
      "Sid": "DecryptViaSsm",
      "Effect": "Allow",
      "Action": "kms:Decrypt",
      "Resource": "arn:aws:kms:ap-southeast-2:<ACCOUNT_ID>:key/*",
      "Condition": { "StringEquals": { "kms:ViaService": "ssm.ap-southeast-2.amazonaws.com" } }
    }
  ]
}
```

### 3c. `silent-ring-devices-policy`

Registration is an upsert (`UpdateItem`); unregistering is `DeleteItem`.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "Table",
      "Effect": "Allow",
      "Action": ["dynamodb:UpdateItem", "dynamodb:DeleteItem"],
      "Resource": "arn:aws:dynamodb:ap-southeast-2:<ACCOUNT_ID>:table/silent-ring"
    }
  ]
}
```

### 3d. `silent-ring-rings-policy`

Read-only ring history.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "Table",
      "Effect": "Allow",
      "Action": "dynamodb:Query",
      "Resource": "arn:aws:dynamodb:ap-southeast-2:<ACCOUNT_ID>:table/silent-ring"
    }
  ]
}
```

### 3e. `silent-ring-ack-policy`

Ack (`UpdateItem`), ring lookup and device list (`Query`), pruning (`DeleteItem`), and the FCM service account.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "Table",
      "Effect": "Allow",
      "Action": ["dynamodb:UpdateItem", "dynamodb:Query", "dynamodb:DeleteItem"],
      "Resource": "arn:aws:dynamodb:ap-southeast-2:<ACCOUNT_ID>:table/silent-ring"
    },
    {
      "Sid": "ReadFcmServiceAccount",
      "Effect": "Allow",
      "Action": "ssm:GetParameter",
      "Resource": "arn:aws:ssm:ap-southeast-2:<ACCOUNT_ID>:parameter/silent-ring/fcm-service-account"
    },
    {
      "Sid": "DecryptViaSsm",
      "Effect": "Allow",
      "Action": "kms:Decrypt",
      "Resource": "arn:aws:kms:ap-southeast-2:<ACCOUNT_ID>:key/*",
      "Condition": { "StringEquals": { "kms:ViaService": "ssm.ap-southeast-2.amazonaws.com" } }
    }
  ]
}
```

**Check:** each role shows two policies: `AWSLambdaBasicExecutionRole` (AWS managed) and its inline policy.

## 4. Lambda functions

### 4a. The five functions

| Function name | Execution role | Handles |
|---------------|----------------|---------|
| `silent-ring-authorizer` | `silent-ring-authorizer-role` | API key check for every route |
| `silent-ring-ring` | `silent-ring-ring-role` | `POST /ring` |
| `silent-ring-devices` | `silent-ring-devices-role` | `POST /devices`, `DELETE /devices/{deviceId}` |
| `silent-ring-rings` | `silent-ring-rings-role` | `GET /rings` |
| `silent-ring-ack` | `silent-ring-ack-role` | `POST /rings/{ringId}/ack` |

All five use the same code and the same handler, the console default **`lambda_function.lambda_handler`**. It looks at each request: authorizer requests go to the key check, and API requests go to the code for their route (for example `POST /ring`). So the route paths in step 7b must be typed exactly as shown.

### 4b. Steps for each function

1. **Lambda → Functions → Create function → Author from scratch.**

   | Setting | Value |
   |---------|-------|
   | Function name | from the table |
   | Runtime | **Python 3.13** |
   | Architecture | **arm64** |
   | Permissions → Change default execution role | **Use an existing role** → the role from the table |
   | Additional configurations | leave everything off (no function URL, **no VPC**) |

   Click **Create function**.

2. **Code.** In the **Code** tab, open `lambda_function.py` in the editor and delete the sample code. In VS Code, open [backend/src/lambda_function.py](../backend/src/lambda_function.py), press `Ctrl+A`, `Ctrl+C`, then paste it into the console editor. Click **Deploy** and wait for *"Successfully updated the function"*.

3. **Handler.** Nothing to change. **Runtime settings** should show the default Handler **`lambda_function.lambda_handler`**. If it was changed to something else, set it back with **Runtime settings → Edit**.

4. **Powertools layer.** Scroll to **Layers → Add a layer**.
   - Choose **AWS layers**, pick **`AWSLambdaPowertoolsPythonV3-python313-arm64`**, choose the **highest version**, and click **Add**.
   - If it isn't in the list, choose **Specify an ARN** and enter `arn:aws:lambda:ap-southeast-2:017000801446:layer:AWSLambdaPowertoolsPythonV3-python313-arm64:<version>`. The latest version number is on the Powertools docs page ("Lambda Layer" section).
   - Use the same version on all five functions.

5. **Memory and timeout.** **Configuration → General configuration → Edit**: Memory **512 MB**, Timeout **0 min 10 sec**. Leave ephemeral storage at 512 MB. Click **Save**.

6. **Environment variables.** **Configuration → Environment variables → Edit → Add environment variable**, four times:

   | Key | Value |
   |-----|-------|
   | `TABLE_NAME` | `silent-ring` |
   | `SSM_PREFIX` | `/silent-ring` |
   | `POWERTOOLS_SERVICE_NAME` | `silent-ring` |
   | `POWERTOOLS_METRICS_NAMESPACE` | `SilentRing` |

   Click **Save**. `POWERTOOLS_METRICS_NAMESPACE` is required: without it the ring and ack functions fail when they publish the `FcmFailures` metric.

7. **Optional: log retention.** Logs are kept forever by default. To save cost, go to **Configuration → Monitoring and operations tools → Logging configuration**, open the log group, then **Actions → Edit retention setting → 1 month**. (The log group appears after the first invocation, so you can also do this after step 5.)

**Check:** five functions. On each one, the overview shows **1 layer**, the runtime reads *Python 3.13 (arm64)*, and the handler is `lambda_function.lambda_handler`.

## 5. Console tests (before the API exists)

These check the IAM permissions and code without involving API Gateway. On each function's **Test** tab: **Create new event**, give it a name, paste the JSON, **Save**, then **Test**.

| Function | Event JSON (from `backend/events/`) | Expected result |
|----------|--------------------------------------|-----------------|
| `silent-ring-authorizer` | `authorizer.json` as is (the key is the placeholder `<device-key>`) | `{"isAuthorized": false}`. That proves it read both keys from SSM. An `AccessDeniedException` means policy 3a is wrong. **Don't** put a real key into a saved test event. |
| `silent-ring-ring` | `ring.json` | `statusCode: 200`, body `{"ringId": "01…", "deduped": false, "sent": 0, "failed": 0}`. If you test again within 10 s, the body is `{"deduped": true}`. |
| `silent-ring-rings` | `rings_get.json` | `statusCode: 200` with the test ring in `items` |
| `silent-ring-devices` | `devices_delete.json` | `statusCode: 204` |
| `silent-ring-ack` | `ack_post.json` | `statusCode: 404` ("ring not found"), because the ring ID in the sample doesn't exist. That's the expected result. |

If a test fails, the error and log output are on the same page. See *Troubleshooting* at the end.

## 6. Access-log group

**CloudWatch → Log groups → Create log group**

| Setting | Value |
|---------|-------|
| Log group name | `/aws/apigateway/silent-ring-api` |
| Retention | 1 month |
| Log class | Standard |

## 7. HTTP API

### 7a. Create the API

**API Gateway → Create API → HTTP API → Build.**

1. **Create and configure integrations:** don't add any integrations yet. API name: `silent-ring-api`. IP address type: **IPv4**. Click **Next**.
2. **Configure routes:** add none. Click **Next**.
3. **Define stages:** keep the single stage **`$default`** with **Auto-deploy on**. Click **Next → Create**.

### 7b. Routes

**Develop → Routes → Create**, five times (method, then path):

| Method | Path |
|--------|------|
| `POST` | `/ring` |
| `POST` | `/devices` |
| `DELETE` | `/devices/{deviceId}` |
| `GET` | `/rings` |
| `POST` | `/rings/{ringId}/ack` |

Type the curly braces literally. Don't add `ANY` or `$default` routes.

### 7c. Integrations

**Develop → Integrations → Attach integrations to routes.** For each route, select it, then **Create and attach an integration**:

| Route | Integration type | Lambda function |
|-------|------------------|-----------------|
| `POST /ring` | Lambda function | `silent-ring-ring` |
| `POST /devices` | Lambda function | `silent-ring-devices` |
| `DELETE /devices/{deviceId}` | **Choose an existing integration** | the `silent-ring-devices` one created above |
| `GET /rings` | Lambda function | `silent-ring-rings` |
| `POST /rings/{ringId}/ack` | Lambda function | `silent-ring-ack` |

For each new integration: AWS Region **ap-southeast-2**, then under *Advanced settings* use **Payload format version 2.0** (the default) and keep **Grant API Gateway permission to invoke your Lambda function** ticked. Click **Create**.

### 7d. Authorizer (on every route)

HTTP APIs have no API-wide default authorizer, so it must be attached to each of the 5 routes.

**Develop → Authorization → Attach authorizers to routes.** Select `POST /ring`, then **Create and attach an authorizer**:

| Setting | Value |
|---------|-------|
| Authorizer type | **Lambda** |
| Name | `silent-ring-key-authorizer` |
| AWS Region | ap-southeast-2 |
| Lambda function | `silent-ring-authorizer` |
| Payload format version | **2.0** |
| Response mode | **Simple** |
| Identity sources | `$request.header.x-api-key`. **Replace** the default `$request.header.Authorization`. |
| Authorizer caching | **On**, TTL **3600** seconds (the maximum) |
| Invoke permissions | **Automatically grant API Gateway permission to invoke your Lambda function**: on |

Click **Create and attach**. Then, for each of the other four routes: select the route, choose `silent-ring-key-authorizer` from the dropdown, and click **Attach authorizer**.

**Check:** in **Develop → Routes**, every one of the 5 routes shows the authorizer badge, and none says *No authorization*.

### 7e. Throttling

**Protect → Throttling → Default route throttling → Edit** (stage `$default`): turn it on, **Burst limit 10**, **Rate limit 5**. Click **Save**.

### 7f. Access logs

**Monitor → Logging → Select stage `$default` → Edit.**

- Turn **Access logging** on.
- Log destination: `arn:aws:logs:ap-southeast-2:<ACCOUNT_ID>:log-group:/aws/apigateway/silent-ring-api`. Don't add a `:*` at the end.
- Log format: click **JSON** to fill in the default.
- Click **Save**.

### 7g. Invoke URL

**API → Deploy → Stages → `$default`** (or the API's main page) shows the **Invoke URL**, for example `https://abc123defg.execute-api.ap-southeast-2.amazonaws.com`. There's no stage name in the path and no trailing slash.

- [ ] Note it down. You need it for `API_BASE_URL` (app) and in `config.h` (ESP32).

## 8. Smoke test

In PowerShell, set your values, then paste the helper:

```powershell
$api = "https://abc123defg.execute-api.ap-southeast-2.amazonaws.com"   # your invoke URL
$deviceKey = "<device key>"
$appKey = "<app key>"

function Call($method, $path, $key, $body) {
  $h = @{}; if ($key) { $h["x-api-key"] = $key }
  try {
    $r = Invoke-WebRequest -Method $method -Uri "$api$path" -Headers $h -ContentType "application/json" -Body $body -UseBasicParsing
    "$($r.StatusCode) $($r.Content)"
  } catch { "$($_.Exception.Response.StatusCode.value__) $($_.ErrorDetails.Message)" }
}
$ring = '{"deviceId":"smoke-test","code":"10509090"}'
```

Wait more than 10 s after the console ring test, then run these one at a time:

| Command | Expected |
|---------|----------|
| `Call POST /ring $null $ring` | `401` (no key; API Gateway rejects it without calling the authorizer) |
| `Call POST /ring "wrong" $ring` | `403` |
| `Call POST /ring $appKey $ring` | `403` (the app key may not ring) |
| `Call POST /ring $deviceKey $ring` | `200 {"ringId":"01…","deduped":false,"sent":0,"failed":0}` |
| `Call POST /ring $deviceKey $ring` (again within 10 s) | `200 {"deduped":true}` |
| `Call GET "/rings?limit=5" $appKey $null` | `200 {"items":[…],"nextCursor":…}` showing the rings |
| `Call GET /rings $deviceKey $null` | `403` |

`sent` stays at 0 until a phone registers with the app (Phase 4).

The keys live only in this PowerShell window. Close it afterwards; don't save them into a script file.

---

## Done: T3.11 checklist

- [ ] 3 SecureStrings under `/silent-ring/`
- [ ] Table `silent-ring` is Active, with TTL on `expiresAt`, PITR on and deletion protection on
- [ ] 5 roles, each with `AWSLambdaBasicExecutionRole` plus its inline policy
- [ ] 5 functions: Python 3.13, arm64, 512 MB, 10 s, Powertools layer, 4 environment variables, handler `lambda_function.lambda_handler`
- [ ] All 5 console tests gave the expected results
- [ ] `silent-ring-api`: 5 routes, each with an integration **and** the authorizer; throttling 5 rps / burst 10; access logs on
- [ ] All smoke tests gave the expected status codes
- [ ] The invoke URL is noted down

---

## Updating the code later

All five functions run the same file, so keep them identical:

1. Run `pytest` and `ruff check .` in `backend/`.
2. In **each** of the five functions: Code tab → open `lambda_function.py` → select all → paste the new file → **Deploy**.
3. Re-run the smoke test (step 8).

Handlers, layers, environment variables and roles stay as they are.

## Rotating a key

- **Device key or app key:** generate a new one (step 1a), then edit the parameter in SSM and save it. Lambdas pick up the new value within 5 minutes. Authorizer results are cached for an hour, so the old key keeps working for up to about 65 minutes. Then update `config.h` and reflash (device key), or rebuild the app with the new `--dart-define` (app key).
- **FCM service account:** see "Rotating the service-account key" in `docs/firebase-setup.md`.

## Troubleshooting

| Symptom | Likely cause |
|---------|--------------|
| `Runtime.HandlerNotFound` / *Handler '…' missing* | The handler isn't `lambda_function.lambda_handler` (step 4b.3), or the file in the editor isn't named `lambda_function.py` |
| `404 {"error": "not found"}` from a function | The route's method or path in API Gateway doesn't exactly match step 7b (e.g. `/ring/` or `{deviceID}`) |
| `No module named 'aws_lambda_powertools'` | Powertools layer missing, or the x86 layer on an arm64 function (step 4b.4) |
| `AccessDeniedException … ssm:GetParameter` | `<ACCOUNT_ID>` not replaced, a typo in a parameter name, or a parameter created in another region |
| `AccessDeniedException … dynamodb:…` | That action is missing from the function's inline policy, or the table name or region is wrong |
| `ResourceNotFoundException` (DynamoDB) | `TABLE_NAME` wrong, or the table is in another region |
| `SchemaValidationError: Must contain a metric namespace` | `POWERTOOLS_METRICS_NAMESPACE` not set (step 4b.6) |
| `Task timed out after 3.00 seconds` | Timeout not raised to 10 s (step 4b.5) |
| API returns **401** with a key | Identity source is still `Authorization`, not `$request.header.x-api-key` (step 7d) |
| API returns **403** with the right key | Wrong key for that route (the device key is only for `/ring`), or the key in SSM has stray spaces or newlines. Check the authorizer's logs. |
| API returns **404** `Not Found` | Route path or method typo, or a stage name added to the URL |
| API returns **500** `Internal Server Error` immediately | The integration is missing its invoke permission (step 7c), or the Lambda crashed. Check the function's logs. |
| Route works without a key | The authorizer isn't attached to that route (step 7d) |
Ring log shows `"failed"` > 0 and *Could not get an FCM access token* | The service-account JSON in SSM is incomplete or isn't valid JSON |
