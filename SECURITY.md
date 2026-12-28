# Security policy

Treat all attachments as potentially private and malicious. Never put credentials, personal documents or authentication headers in issue reports, logs, examples or test fixtures. Client-side validation is not a malware scanner or authorization boundary: enforce authorization, content validation, byte limits, quotas and scanning on your server. Never overwrite or delete the original selected file. Do not automatically fetch untrusted attachment URLs. Use a trusted exact HTTPS endpoint and reconcile uncertain write outcomes before retrying.

Report vulnerabilities privately through the contact information on [Dixit Pambhar's portfolio](https://dixit-pambhar.vercel.app/). Include minimal steps using synthetic input, the package and Flutter versions, affected platform, and impact. Never include real files, tokens or credentials. No regulatory compliance claim is made.
