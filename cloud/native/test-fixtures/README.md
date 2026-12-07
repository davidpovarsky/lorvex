# Immutable native v5 envelope

`released-v5-native-envelope.json` is the one real outbox envelope emitted by
the immutable original helper during accepted rolling HTTP probe
`job_94a7222579d2`, `original-v5-offline.stdout`. The source account and task were
synthetic and disposable; no account credentials or tokens are included.

Original helper SHA-256:
`348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8`

Fixture SHA-256:
`70338e09e23d076b85c6372d192b9eec81af96a6433cf122f497206dbbdbf850`

The envelope payload string is retained exactly, including the original rich
document and component state. Only the surrounding envelope JSON indentation
was formatted for this fixture. The migration test validates it through the
original SyncEnvelope and payload contract APIs before storing it in the old
schema's outbox. It is test data and is not packaged with the product helper.
