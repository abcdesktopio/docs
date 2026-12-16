# abcdesktop Cilium Network Policies Documentation

## 1. Overview

This document provides technical documentation for the **CiliumNetworkPolicy** (v2) configuration used to secure the abcdesktop Kubernetes environment. It implements a zero-trust, label-based micro-segmentation model that strictly controls ingress and egress network traffic across core services, user desktop sessions, containerized applications, and Kubernetes infrastructure components.

### Policy Architecture Pattern

The network policy design relies on two complementary naming conventions:

* **`*-rights` (Ingress Policies):** Applied to target services (e.g., `mongodb-od`, `memcached-od`) via `endpointSelector`. They define which source pods (identified by labels) and ports are permitted to send incoming traffic to the service.
* **`*-permits` (Egress Policies):** Applied to client or source pods via `endpointSelector` (typically using `netpol/<service>: 'true'` labels). They authorize pods to initiate outgoing traffic toward specific internal destinations, Kubernetes system services, or external networks (`world`).

> **Baseline Isolation Note:** The global open baseline policy (`abcdesktop-rights`) is commented out by default. Consequently, Cilium enforces a strict default-deny posture for endpoints selected by policies, ensuring pods only communicate over explicitly defined ports and protocols.

---

## 2. Network Flow Architecture Diagram

The following Mermaid diagram illustrates the authorized ingress and egress network flows across all components defined in the policy manifest.

```mermaid
flowchart TD
    classDef external fill:#f9f,stroke:#333,stroke-width:2px,color:#000
    classDef infra fill:#e1f5fe,stroke:#0277bd,stroke-width:2px,color:#000
    classDef core fill:#e8f5e9,stroke:#2e7d32,stroke-width:2px,color:#000
    classDef user fill:#fff3e0,stroke:#ef6c00,stroke-width:2px,color:#000

    World((Internet / World)):::external
    KubeDNS[kube-dns<br/>ns: kube-system]:::infra
    KubeAPI[kube-apiserver]:::infra
    KubeMon[kube-monitor<br/>Metrics & Graylog]:::infra

    Router[router-od]:::core
    Nginx[nginx-od]:::core
    Pyos[pyos-od]:::core
    Console[console-od]:::core
    Speedtest[speedtest-od]:::core
    Mongo[mongodb-od]:::core
    Memcached[memcached-od]:::core
    OpenLDAP[openldap-od]:::core

    X11[x11server<br/>User Desktop Session]:::user
    OcApp[ocapplication<br/>Containerized App]:::user

    %% Unfiltered Ingress
    World -->|TCP 8000, 8443| Router
    World -->|TCP 389, 636, 10389, 10636| OpenLDAP

    %% Core Internal Flows
    Router -->|TCP 8000| Nginx
    Nginx -->|TCP 8000| Nginx
    Pyos -->|TCP 8000| Nginx
    Pyos <-->|TCP 8000| Pyos
    Console -->|TCP 8000| Console
    Speedtest -->|TCP 8080| Speedtest

    %% Databases & Directory Flows
    Pyos -.->|TCP 27017| Mongo
    Pyos -.->|TCP 11211| Memcached
    Pyos -.->|TCP 389, 636, 10389, 10636| OpenLDAP

    %% User Session & App Flows
    OcApp -->|TCP 6000 X11<br/>TCP 4713 Audio<br/>TCP 631 Print| X11
    Pyos -.->|TCP 6081 VNC<br/>TCP 29780-29789| X11

    %% Kubernetes Infrastructure & Monitoring
    Pyos -.->|TCP 443, 6443, 8443| KubeAPI
    X11 -->|ANY 53| KubeDNS
    OcApp -->|ANY 53| KubeDNS
    KubeMon -->|Metrics| Nginx & Pyos & Mongo & Memcached & Speedtest

    %% External Egress
    Pyos -->|TCP 443 OAuth| World
    X11 -->|TCP/UDP 80, 443, 88| World
    OcApp -->|TCP/UDP 80, 443, 88| World
```

*(Note: Dashed arrows represent communications enabled when the source pod carries the corresponding `netpol/*: 'true'` label.)*

---

## 3. Detailed Policy Matrix

### 3.1 Core Services & Routing

| Policy Name | Target Endpoint Selector | Direction | Allowed Peer / Destination | Ports & Protocols | Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `router-rights` | `run: router-od` | Ingress | Any source *(unfiltered)* | TCP `8000`, `8443` | Entry point for external and internal user traffic. |
| `router-permits` | `netpol/router: 'true'` | Egress | `run: nginx-od` | TCP `8000` | Forwards routed HTTP traffic to the Nginx front-end. |
| `nginx-rights` | `run: nginx-od` | Ingress | `netpol/nginx: 'true'`, `netpol/pyos: 'true'`, `netpol/router: 'true'`, `kube-monitor` (`netpol/metrics: 'true'`) | TCP `8000` | Accepts traffic from router, orchestrator (`pyos`), peers, and metrics scraper. |
| `nginx-permits` | `netpol/nginx: 'true'` | Egress | `run: nginx-od` | TCP `8000` | Allows Nginx instances to communicate with `nginx-od`. |
| `pyos-rights` | `run: pyos-od` | Ingress / Egress | **Ingress:** `netpol/pyos: 'true'`, `kube-monitor` (`netpol/metrics: 'true'`)<br>**Egress:** `netpol/pyos: 'true'` (TCP `8000`), `world` (TCP `443`) | TCP `8000`, `443` | Handles control plane API requests, `pyos` peer self-syncing, and external OAuth calls. |
| `pyos-permits` | `netpol/pyos: 'true'` | Egress | `run: pyos-od` | TCP `8000` | Permits authorized pods to reach the `pyos-od` service. |
| `console-rights` | `run: console-od` | Ingress | `netpol/console: 'true'` | TCP `8000` | Restricts access to the web console service. |
| `console-permits` | `netpol/console: 'true'` | Egress | `run: console-od` | TCP `8000` | Grants outbound access to `console-od`. |
| `speedtest-rights` | `run: speedtest-od` | Ingress | `netpol/speedtest: 'true'`, `kube-monitor` (`netpol/metrics: 'true'`) | TCP `8080` | Allows bandwidth test clients and monitoring to reach `speedtest-od`. |
| `speedtest-permits` | `netpol/speedtest: 'true'` | Egress | `run: speedtest-od` | TCP `8080` | Grants outbound access to `speedtest-od`. |

### 3.2 User Desktop Sessions & Applications

| Policy Name | Target Endpoint Selector | Direction | Allowed Peer / Destination | Ports & Protocols | Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `ocapplications-permits` | `netpol/ocapplication: 'true'` | Egress | `type: 'x11server'`<br>`kube-dns` (`kube-system`)<br>`world` | **X11:** TCP `6000` (X11), `4713` (PulseAudio), `631` (CUPS)<br>**DNS:** ANY `53`<br>**World:** ANY `443`, `88` (Kerberos); TCP `80` | Enables containerized apps to render graphics/audio/printing on the user desktop, resolve DNS, and access web/Kerberos services. |
| `ocuser-rights` | `type: 'x11server'` | Ingress / Egress | **Ingress:** `netpol/ocapplication: 'true'`, `netpol/ocuser: 'true'`<br>**Egress:** `kube-dns` (`kube-system`), `world` | **Ingress (App):** TCP `6000`, `4713`, `631`<br>**Ingress (User):** TCP `6081` (Websockify), `29780-29789`<br>**Egress:** ANY `53`, `443`, `88`; TCP `80` | Secures the user desktop pod, separating app display protocols from VNC/Websockify streaming ports. |
| `ocuser-permits` | `netpol/ocuser: 'true'` | Egress | `type: 'x11server'` | TCP `6081`, `29780-29789`, `631` | Permits desktop proxy/management components to connect to user X11 sessions *(Note: TCP `631` is blocked on `ocuser-rights` ingress)*. |

### 3.3 Databases & Directory Services

| Policy Name | Target Endpoint Selector | Direction | Allowed Peer / Destination | Ports & Protocols | Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `memcached-rights` | `run: memcached-od` | Ingress | `netpol/memcached: 'true'`, `kube-monitor` (`netpol/metrics: 'true'`) | TCP `11211` | Restricts Memcached cache access to authorized clients and metrics collectors. |
| `memcached-permits` | `netpol/memcached: 'true'` | Egress | `run: memcached-od` | TCP `11211` | Grants outbound connectivity to `memcached-od`. |
| `mongodb-rights` | `run: mongodb-od` | Ingress | `netpol/mongodb: 'true'`, `kube-monitor` (`netpol/metrics: 'true'`) | TCP `27017` | Restricts MongoDB database access to authorized clients and metrics collectors. |
| `mongodb-permits` | `netpol/mongodb: 'true'` | Egress | `run: mongodb-od` | TCP `27017` | Grants outbound connectivity to `mongodb-od`. |
| `ldap-rights` | `run: openldap-od` | Ingress | Any source *(unfiltered)* | TCP `389`, `636`, `10389`, `10636` | Accepts LDAP/LDAPS queries (ports `10389`/`10636` are designated for demo setups). |
| `ldap-permits` | `netpol/ldaps: 'true'` | Egress | `run: openldap-od`<br>`world` | **Internal:** TCP `389`, `636`, `10389`, `10636`<br>**World:** TCP `389`, `636` | Allows pods to authenticate against internal OpenLDAP or external enterprise directories. |

### 3.4 Infrastructure, Storage, Auth & Observability

| Policy Name | Target Endpoint Selector | Direction | Allowed Peer / Destination | Ports & Protocols | Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `coredns-permits` | `netpol/dns: 'true'` | Egress | `k8s-app: kube-dns` (`kube-system`) | ANY `53` | Permits cluster DNS resolution. |
| `apiserver-permits` | `netpol/api: 'true'` | Egress | `kube-apiserver` entity<br>CIDR `10.96.0.0/12` | **Entity:** TCP `6443`, `8443`<br>**CIDR:** TCP `443` | Enables `pyos` to orchestrate pods via the Kubernetes API server. |
| `authentication-permits` | `netpol/auth: 'true'` | Egress | `world` | TCP `443` (OAuth), ANY `88` (Kerberos) | Permits external identity provider and KDC authentication. |
| `https-permits` | `netpol/https: 'true'` | Egress | `world` | ANY `443` | Grants general outbound HTTPS/QUIC access. |
| `smtp-permits` | `netpol/smtp: 'true'` | Egress | `world` | TCP `25`, `465`, `587` | Permits outbound email delivery. |
| `storage-permits` | `netpol/cifs: 'true'` | Egress | `world` | UDP `137`, `138`<br>TCP `139`, `445`, `2049` | Permits mounting external SMB/CIFS and NFS file shares. |
| `graylog-permits` | `netpol/graylog: 'true'` | Egress | `k8s-app: graylog` (`kube-monitor`) | UDP `1514`, TCP `12201` | Forwards syslog and GELF log streams to Graylog. |

---

## 4. Pod Label Reference Guide

To grant a pod permission to communicate with specific services or external endpoints, apply the corresponding labels from the table below to the pod metadata:

| Pod Label | Target Destination / Entity | Authorized Ports & Protocols | Granted Capability |
| :--- | :--- | :--- | :--- |
| `netpol/api: 'true'` | `kube-apiserver` & CIDR `10.96.0.0/12` | TCP `443`, `6443`, `8443` | Access to the Kubernetes API Server for pod orchestration. |
| `netpol/auth: 'true'` | `world` | TCP `443`, ANY `88` | Outbound authentication via external OAuth (`443`) and Kerberos (`88`). |
| `netpol/cifs: 'true'` | `world` | UDP `137`, `138`; TCP `139`, `445`, `2049` | Outbound mounting of external SMB/CIFS and NFS file shares. |
| `netpol/console: 'true'` | `run: console-od` | TCP `8000` | Access to the abcdesktop web console service. |
| `netpol/dns: 'true'` | `kube-dns` (`kube-system`) | ANY `53` | Cluster internal and external DNS resolution. |
| `netpol/graylog: 'true'` | `graylog` (`kube-monitor`) | UDP `1514`, TCP `12201` | Forwarding syslog and GELF log streams to Graylog. |
| `netpol/https: 'true'` | `world` | ANY `443` | General outbound HTTPS/QUIC web access. |
| `netpol/ldaps: 'true'` | `run: openldap-od` & `world` | TCP `389`, `636` *(+ `10389`, `10636` internal)* | Access to internal OpenLDAP and external LDAP/LDAPS directories. |
| `netpol/memcached: 'true'` | `run: memcached-od` | TCP `11211` | Access to the Memcached caching service. |
| `netpol/metrics: 'true'` | `nginx`, `pyos`, `mongodb`, `memcached`, `speedtest` | Target service ports | Applied to monitoring pods in `kube-monitor` to scrape metrics. |
| `netpol/mongodb: 'true'` | `run: mongodb-od` | TCP `27017` | Access to the MongoDB database service. |
| `netpol/nginx: 'true'` | `run: nginx-od` | TCP `8000` | Access to the Nginx front-end web server. |
| `netpol/ocapplication: 'true'` | `type: 'x11server'`, `kube-dns`, `world` | TCP `6000`, `4713`, `631`, `80`; ANY `53`, `443`, `88` | Marks containerized user applications (display, audio, print, DNS, web). |
| `netpol/ocuser: 'true'` | `type: 'x11server'` | TCP `6081`, `29780-29789` *(+ `631` egress)* | Access to user desktop VNC/Websockify streaming ports. |
| `netpol/pyos: 'true'` | `run: pyos-od` & `run: nginx-od` | TCP `8000` | Access to the `pyos` control plane API and Nginx front-end. |
| `netpol/router: 'true'` | `run: nginx-od` | TCP `8000` | Forwards incoming traffic from router pods to Nginx. |
| `netpol/smtp: 'true'` | `world` | TCP `25`, `465`, `587` | Outbound email delivery via SMTP/SMTPS. |
| `netpol/speedtest: 'true'` | `run: speedtest-od` | TCP `8080` | Access to the network bandwidth speedtest service. |

---

## 5. Security Audit & Hardening Recommendations

While the manifest enforces strong baseline micro-segmentation across core services, a security audit reveals several overly permissive rules, unused/demo configurations, and opportunities for tighter defense-in-depth controls.

### 5.1 Summary of Identified Risks

| Severity | Policy / Component | Finding | Potential Impact |
| :--- | :--- | :--- | :--- |
| **High** | `ldap-rights` | Ingress rule omits `fromEndpoints` / `fromEntities`, allowing traffic from **all internal and external sources** on LDAP ports (`389`, `636`, `10389`, `10636`). | Any compromised pod in the cluster (or external caller if exposed) can query or brute-force the directory service. |
| **Medium** | `router-rights` | Ingress rule omits source selectors (`fromEndpoints` / `fromEntities`) on ports `8000` and `8443`. | Any pod in the cluster can directly bypass front-end ingress controllers and hit `router-od`. |
| **Medium** | `ldap-rights` & `ldap-permits` | Cleartext LDAP (`389`, `10389`) and non-standard demo ports (`10389`, `10636`) are enabled by default. | Credentials or directory queries transmitted over port `389` are vulnerable to sniffing; demo ports expand the attack surface. |
| **Medium** | `ocapplications-permits` & `ocuser-rights` | Unrestricted egress to `world` on ports `80`, `443`, and `88`, plus cleartext HTTP (`80`) and SMB/NetBIOS (`137-139`) in `storage-permits`. | Malicious or compromised user sessions/apps can exfiltrate data to arbitrary internet endpoints or abuse legacy protocols. |
| **Low** | `pyos-rights` & `ocuser-rights` | Missing explicit egress rules on `pyos-rights` for databases/K8s API (relying entirely on additive `netpol/*` labels) and asymmetric port `631` in `ocuser-permits`. | Configuration drift if pod labels are misapplied; minor policy hygiene issue on port `631` (allowed in `ocuser-permits` egress but denied in `ocuser-rights` ingress). |
| **Info** | `abcdesktop-rights` | Commented-out allow-all baseline policy remains in the manifest. | Risk of accidental uncommenting during maintenance, which would disable default-deny isolation across the entire namespace. |

---

### 5.2 Actionable Hardening Recommendations

#### 1. Restrict Ingress on `openldap-od` (`ldap-rights`)
Add a `fromEndpoints` selector to `ldap-rights` so that only pods carrying `netpol/ldaps: 'true'` can reach the internal OpenLDAP server, and remove the demo ports (`10389`, `10636`) as well as cleartext port `389` if LDAPS (`636`) is supported:

```yaml
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: ldap-rights
spec:
  endpointSelector:
    matchLabels:
      run: openldap-od
  ingress:
  - fromEndpoints:
    - matchLabels:
        netpol/ldaps: 'true'
    toPorts:
    - ports:
      - port: "636"
        protocol: TCP
```

#### 2. Scope Ingress on `router-od` (`router-rights`)
If external traffic enters through a dedicated Ingress Controller (e.g., `ingress-nginx` or Cilium Ingress/Gateway API), restrict `router-rights` ingress exclusively to that Ingress Controller's namespace/labels and `kube-monitor` instead of leaving `fromEndpoints` omitted:

```yaml
  ingress:
  - fromEntities:
    - ingress
    - host
    - remote-node
    toPorts:
    - ports:
      - port: "8443"
        protocol: TCP
      - port: "8000"
        protocol: TCP
```

#### 3. Enforce Encrypted Protocols & Eliminate Legacy Ports

* **LDAP (`ldap-permits`):** Remove TCP `389` and demo ports `10389`/`10636` in production to enforce TLS-encrypted LDAPS (`636`).
* **Storage (`storage-permits`):** Remove NetBIOS ports (`UDP 137`, `UDP 138`, `TCP 139`) unless legacy Windows file sharing is strictly required; restrict egress to SMBv3 (`TCP 445`) or NFSv4 (`TCP 2049`) targeting specific file server CIDRs (`toCIDR`) rather than `world`.
* **SMTP (`smtp-permits`):** Remove cleartext port `25` if your mail relay supports STARTTLS (`587`) or SMTPS (`465`), and restrict destination IPs/FQDNs to your corporate mail relay.

#### 4. Constrain `world` Egress with `toCIDR` or `toFQDNs`

Instead of granting blanket `toEntities: [world]` access:
* **Identity Providers (`authentication-permits`, `pyos-rights`):** Use Cilium's DNS-aware `toFQDNs` rules to restrict outbound port `443` traffic solely to your OAuth/OIDC provider domains (e.g., `login.microsoftonline.com`, `accounts.google.com`, or internal Keycloak FQDNs).
* **User Sessions (`ocuser-rights`, `ocapplications-permits`):** If corporate policy requires web filtering, route user egress through an explicit HTTP/HTTPS proxy CIDR or apply `toFQDNs` allowlists.

#### 5. Clean Up Policy Hygiene & Default-Deny Safeguards

* **Remove `abcdesktop-rights`:** Delete the commented-out `abcdesktop-rights` block from production manifests to prevent accidental activation of namespace-wide allow-all rules.
* **Align `ocuser-permits`:** Remove TCP `631` (CUPS) from `ocuser-permits` egress, as `ocuser-rights` explicitly restricts printing traffic to `netpol/ocapplication: 'true'` pods only.
* **Add Explicit Egress Deny Fallback:** Ensure Cilium is configured with policy enforcement mode set to `default` (or `always`) so that any pod without a matching policy cannot bypass segmentation.
