# Cilium Network Policies Architecture in abcdesktop

This document explains how network security rules are structured and enforced in the `abcdesktop` Kubernetes configuration using `CiliumNetworkPolicy` resources, including network flow diagrams and a security hardening audit.

---

## 1. Core Architectural Pattern: Rights vs. Permits

The configuration relies on a **dual-policy model** using Kubernetes pod labels to decouple network access **receivers** from **initiators**:

1. **`*-rights` Policies (Ingress / Target side):**
   - Select specific service pods via their identity label (e.g., `run: memcached-od`, `run: mongodb-od`, `type: x11server`).
   - Define **which pods are allowed to connect to them** and on which ports.
2. **`*-permits` Policies (Egress / Client side):**
   - Select client pods that carry a capability label (e.g., `netpol/memcached: 'true'`, `netpol/dns: 'true'`).
   - Grant those pods **outbound egress permission** to reach the corresponding target service and ports.

```mermaid
flowchart LR
    subgraph ClientPod["Client Pod (e.g. pyos-od)"]
        LabelClient["Label: netpol/&lt;service&gt;: 'true'"]
    end

    subgraph TargetPod["Target Pod (e.g. memcached-od)"]
        LabelTarget["Label: run: &lt;service&gt;-od"]
    end

    ClientPod -- "1. Egress allowed by<br/>&lt;service&gt;-permits" --> Firewall{"Cilium Policy Engine<br/>(Both rules required)"}
    Firewall -- "2. Ingress allowed by<br/>&lt;service&gt;-rights" --> TargetPod
```

> **Why this matters:** In Cilium, if a pod is selected by any policy that defines `ingress` or `egress` rules, traffic not explicitly allowed is denied by default. For Pod A to talk to Pod B, **Pod A must have an `egress` permit** (via a `netpol/*` label) **AND Pod B must have a matching `ingress` right** (via its `run` or `type` label).

---

## 2. Baseline Cluster Policy

| Policy Name | Target Pods | Rules | Behavior |
| :--- | :--- | :--- | :--- |
| **`abcdesktop-rights`** | `{}` (All pods in namespace) | `ingress: [{}]`<br>`egress: [{}]` | Acts as an open baseline allowing all ingress and egress traffic across the namespace unless overridden or restricted by more specific policies. *(Note: Often used as a permissive baseline or placeholder before tightening rules).* |

---

## 3. Core Internal Infrastructure & Control Plane Flows

The diagram below illustrates how internal `abcdesktop` components, the edge router, `pyos` control plane, data stores, and `kube-monitor` interact under their respective `*-rights` and `*-permits` rules:

```mermaid
flowchart TD
    External(["External Client / Browser"])
    OAuth(["External OAuth Providers<br/>(0.0.0.0/0)"])
    K8sAPI(["Kubernetes API Server<br/>(kube-apiserver / 10.96.0.0/12)"])

    subgraph Monitoring["Namespace: kube-monitor"]
        Prometheus["Prometheus Scraper<br/>(netpol/metrics: 'true')"]
        Graylog["Graylog Server<br/>(k8s-app: graylog)"]
    end

    subgraph Core["Namespace: abcdesktop (Core & Control Plane)"]
        Router["router-od<br/>(netpol/router: 'true')"]
        Nginx["nginx-od<br/>(netpol/nginx: 'true')"]
        Pyos["pyos-od<br/>(netpol/pyos: 'true', netpol/api: 'true')"]
        Console["console-od"]
        Memcached["memcached-od"]
        MongoDB["mongodb-od"]
        Speedtest["speedtest-od"]
    end

    %% Edge & Routing
    External -->|"TCP 8000, 8443<br/>(router-rights)"| Router
    Router -->|"TCP 8000<br/>(router-permits -> nginx-rights)"| Nginx

    %% Pyos Sync & External
    Pyos <-->|"TCP 8000 Self-Sync<br/>(pyos-rights / pyos-permits)"| Pyos
    Pyos -->|"TCP 443<br/>(pyos-rights egress)"| OAuth
    Pyos -->|"TCP 443, 6443, 8443<br/>(apiserver-permits)"| K8sAPI

    %% Core Services (via netpol/* labels)
    Pyos -.->|"TCP 11211<br/>(memcached-permits -> rights)"| Memcached
    Pyos -.->|"TCP 27017<br/>(mongodb-permits -> rights)"| MongoDB
    Nginx -.->|"TCP 8000<br/>(console-permits -> rights)"| Console
    Nginx -.->|"TCP 8080<br/>(speedtest-permits -> rights)"| Speedtest

    %% Monitoring & Logging
    Prometheus -->|"TCP 8000, 8080, 8443, 11211, 27017<br/>(netpol/metrics: 'true')"| Core
    Core -.->|"UDP 1514, TCP 12201<br/>(graylog-permits)"| Graylog
```

### Internal Service Policy Matrix

| Service | Rights Policy (`ingress`) | Target Pod Selector | Permits Policy (`egress`) | Required Client Label | Allowed Ports & Protocols |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Memcached** | `memcached-rights` | `run: memcached-od` | `memcached-permits` | `netpol/memcached: 'true'` | `11211/TCP` (+ `kube-monitor` metrics) |
| **MongoDB** | `mongodb-rights` | `run: mongodb-od` | `mongodb-permits` | `netpol/mongodb: 'true'` | `27017/TCP` (+ `kube-monitor` metrics) |
| **Console** | `console-rights` | `run: console-od` | `console-permits` | `netpol/console: 'true'` | `8000/TCP` |
| **Speedtest** | `speedtest-rights` | `run: speedtest-od` | `speedtest-permits` | `netpol/speedtest: 'true'` | `8080/TCP` (+ `kube-monitor` metrics) |
| **Nginx** | `nginx-rights` | `run: nginx-od` | `nginx-permits` | `netpol/nginx: 'true'` (in `abcdesktop` ns) | `8000/TCP`, `8443/TCP` (Ingress); `8000/TCP` (Egress) |

---

## 4. Control Plane & Routing Details (`pyos` & `router`)

### `pyos` (Python Orchestration Service)
- **`pyos-rights`**:
  - **Ingress:** Accepts traffic on `8000/TCP` from pods labeled `netpol/pyos: 'true'` and metrics scrapers in `kube-monitor` (`netpol/metrics: 'true'`).
  - **Egress:**
    - Connects to other `netpol/pyos: 'true'` pods on `8000/TCP` for internal state synchronization.
    - Connects to any external IP (`0.0.0.0/0`) on `443/TCP` (HTTPS) to handle OAuth authentication providers.
- **`pyos-permits`**:
  - Grants pods labeled `netpol/pyos: 'true'` egress access to `run: pyos-od` on `8000/TCP`.

### `router` (Edge / Traffic Router)
- **`router-rights`**:
  - **Ingress:** Allows incoming traffic on `8000/TCP` and `8443/TCP` from any source (`toPorts` without `fromEndpoints` restriction).
- **`router-permits`**:
  - **Egress:** Allows pods labeled `netpol/router: 'true'` to forward traffic to `run: nginx-od` on `8000/TCP`.

---

## 5. User Desktop & Application Pod Flows (`ocuser` & `ocapplications`)

User sessions in `abcdesktop` are split between the graphical desktop environment (`x11server` / `ocuser`) and containerized applications (`ocapplication`).

```mermaid
flowchart LR
    subgraph AppPod["Containerized App Pod"]
        OcApp["Label: netpol/ocapplication: 'true'"]
    end

    subgraph DesktopPod["User Desktop Pod (type: x11server)"]
        X11["X11 Display (TCP 6000)<br/>PulseAudio (TCP 4713)<br/>CUPS Print (TCP 631)"]
        VNC["noVNC / Websockify (TCP 6081)<br/>Reserved Ports (TCP 29780-29789)"]
    end

    subgraph ProxyUser["User Session Proxy / Peer"]
        OcUser["Label: netpol/ocuser: 'true'"]
    end

    subgraph ExternalNet["External & Directory Services"]
        DNS["DNS (TCP/UDP 53)"]
        Web["HTTP (TCP 80)<br/>HTTPS / HTTP3 (TCP/UDP 443)"]
        KDC["Kerberos KDC (TCP/UDP 88)"]
    end

    OcApp -->|"TCP 6000 (X11), TCP 4713 (Audio)<br/>(ocapplications-permits -> ocuser-rights)"| X11
    OcUser -->|"TCP 6081 (noVNC), TCP 29780-29789, TCP 631<br/>(ocuser-permits -> ocuser-rights)"| VNC

    OcApp -->|"DNS, HTTP/S, Kerberos<br/>(ocapplications-permits)"| ExternalNet
    DesktopPod -->|"DNS, HTTP/S, Kerberos<br/>(ocuser-rights egress)"| ExternalNet
```

### Graphical Desktop (`ocuser-rights` & `ocuser-permits`)
- **`ocuser-rights`** (targets `type: x11server`):
  - **Ingress from `netpol/ocapplication: 'true'`:**
    - `6000/TCP` (X11 display protocol)
    - `4713/TCP` (PulseAudio sound server)
    - `631/TCP` (CUPS printing service)
  - **Ingress from `netpol/ocuser: 'true'`:**
    - `6081/TCP` (noVNC / Websockify remote display)
    - `29780–29789/TCP` (Reserved port range)
  - **Egress:** Allows outbound DNS (`53/TCP+UDP`), HTTP/HTTPS/HTTP3 (`80/TCP`, `443/TCP+UDP`), and Kerberos KDC (`88/TCP+UDP`).
- **`ocuser-permits`** (targets `netpol/ocuser: 'true'`):
  - Grants egress to `type: x11server` on ports `6081/TCP`, `29780–29789/TCP`, and `631/TCP`.

### Containerized Applications (`ocapplications-permits`)
- Targets pods labeled `netpol/ocapplication: 'true'`.
- **Egress to `type: x11server`:** Ports `6000/TCP` (X11) and `4713/TCP` (PulseAudio) so GUI apps can render video and audio inside the user's desktop pod.
- **Egress to External/Network Services:** Ports `53/TCP+UDP` (DNS), `80/TCP` (HTTP), `443/TCP+UDP` (HTTPS & HTTP/3), and `88/TCP+UDP` (Kerberos).

---

## 6. External & Cluster-Wide Capability Policies

These policies assign modular network capabilities to any pod carrying the corresponding `netpol/*` label:

```mermaid
flowchart LR
    subgraph LabeledPods["Pods with Capability Labels"]
        P_DNS["netpol/dns: 'true'"]
        P_AUTH["netpol/auth: 'true'"]
        P_LDAP["netpol/ldaps: 'true'"]
        P_SMTP["netpol/smtp: 'true'"]
        P_HTTPS["netpol/https: 'true'"]
        P_CIFS["netpol/cifs: 'true'"]
        P_API["netpol/api: 'true'"]
        P_LOG["netpol/graylog: 'true'"]
    end

    P_DNS -->|"coredns-permits<br/>TCP/UDP 53"| T_DNS(["CoreDNS / External DNS"])
    P_AUTH -->|"authentication-permits<br/>TCP 443, TCP/UDP 88"| T_AUTH(["OAuth & Kerberos KDC"])
    P_LDAP -->|"ldap-permits -> ldap-rights<br/>TCP 389, 636, 10389, 10636"| T_LDAP(["OpenLDAP (run: openldap-od) / AD"])
    P_SMTP -->|"smtp-permits<br/>TCP 25, 465, 587"| T_SMTP(["SMTP Mail Relays"])
    P_HTTPS -->|"https-permits<br/>TCP/UDP 443 (0.0.0.0/0)"| T_HTTPS(["External Web / APIs"])
    P_CIFS -->|"storage-permits<br/>UDP 137-138, TCP 139, 445, 2049"| T_CIFS(["SMB/CIFS & NFS Shares"])
    P_API -->|"apiserver-permits<br/>TCP 443, 6443, 8443"| T_API(["Kubernetes API Server"])
    P_LOG -->|"graylog-permits<br/>UDP 1514, TCP 12201"| T_LOG(["Graylog (kube-monitor)"])
```

| Policy Name | Pod Label Selector | Direction | Destination / CIDR | Ports & Protocols | Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`authentication-permits`** | `netpol/auth: 'true'` | Egress | Any | `443/TCP` (HTTPS), `88/TCP+UDP` (Kerberos) | External OAuth & Kerberos authentication |
| **`ldap-permits`** | `netpol/ldaps: 'true'` | Egress | Any | `389/TCP`, `636/TCP` (`10389`, `10636` for demo) | LDAP / LDAPS directory queries |
| **`ldap-rights`** | `run: openldap-od` | Ingress | Any | `389/TCP`, `636/TCP`, `10389/TCP`, `10636/TCP` | Inbound directory requests to OpenLDAP pod |
| **`smtp-permits`** | `netpol/smtp: 'true'` | Egress | Any | `25/TCP`, `465/TCP`, `587/TCP` | Outbound email delivery |
| **`https-permits`** | `netpol/https: 'true'` | Egress | `0.0.0.0/0` | `443/TCP`, `443/UDP` (HTTP/3) | General external HTTPS / web access |
| **`storage-permits`** | `netpol/cifs: 'true'` | Egress | `0.0.0.0/0` | `137/UDP`, `138/UDP`, `139/TCP`, `445/TCP` (SMB/CIFS), `2049/TCP` (NFS) | Network file share mounting |
| **`coredns-permits`** | `netpol/dns: 'true'` | Egress | Any | `53/TCP`, `53/UDP` | Cluster & external DNS resolution |
| **`apiserver-permits`** | `netpol/api: 'true'` | Egress | Entity `kube-apiserver` & CIDR `10.96.0.0/12` | `6443/TCP`, `8443/TCP`, `443/TCP` | Allows `pyos` to manage pods/services via K8s API |
| **`graylog-permits`** | `netpol/graylog: 'true'` | Egress | `k8s-app: graylog` in `kube-monitor` ns | `1514/UDP` (Syslog), `12201/TCP` (GELF) | Centralized log shipping |

---

## 7. Security Audit & Hardening Recommendations

While the file establishes a strong foundation using the `rights`/`permits` model, several rules contain broad permissions, commented-out restrictions, or demo artifacts that should be hardened before production deployment.

### Summary of Findings

| Severity | Policy Name | Finding / Vulnerability | Impact |
| :--- | :--- | :--- | :--- |
| **CRITICAL** | `abcdesktop-rights` | Empty `endpointSelector: {}` with wildcard `ingress: [{}]` and `egress: [{}]`. | **Bypasses all isolation.** In Cilium, additive `allow` rules mean this single policy allows all ingress and egress for every pod in the namespace, rendering all other policies ineffective until removed. |
| **HIGH** | `https-permits`, `storage-permits`, `pyos-rights`, `ocuser-rights`, `ocapplications-permits` | Unrestricted egress to `0.0.0.0/0` (or `toPorts` without destination) without excluding internal RFC1918 cluster/LAN CIDRs. | **Lateral movement & SSRF risk.** Compromised user desktops or apps can scan internal corporate networks, cloud metadata endpoints (`169.254.169.254`), or other Kubernetes namespaces on ports 80, 443, 445, or 2049. |
| **HIGH** | `ocuser-rights` & `ocapplications-permits` | Cross-tenant horizontal access between any `netpol/ocapplication: 'true'` pod and any `type: x11server` pod. | **Session hijacking / X11 sniffing.** Because Cilium network policies match by label rather than per-user dynamic labels, an app in User A's session could potentially connect to User B's X11 (`6000/TCP`) or PulseAudio (`4713/TCP`) port if pod IPs are discovered. |
| **MEDIUM** | `coredns-permits`, `ocuser-rights`, `ocapplications-permits` | DNS egress (`53/TCP+UDP`) allows connections to any IP rather than restricting to `kube-dns` / `coredns`. | **DNS tunneling / exfiltration.** Pods can bypass internal DNS logging/filtering by querying rogue external DNS servers directly. |
| **MEDIUM** | `ldap-permits` & `ldap-rights` | Demo ports (`10389/TCP`, `10636/TCP`) and cleartext LDAP (`389/TCP`) are enabled without `fromEndpoints`/`toEndpoints` restrictions. | Expands attack surface with unencrypted directory traffic and non-production test ports. |
| **LOW** | `router-rights` | Ingress on `8000/TCP` and `8443/TCP` has no `fromEndpoints` or `fromEntities` restriction (commented out in YAML). | Allows any pod inside the cluster to hit the router directly, bypassing upstream ingress controllers or WAFs. |

---

### Actionable Hardening Steps

#### 1. Remove or Replace `abcdesktop-rights` with Default-Deny
Delete `abcdesktop-rights` once all pods have their proper `netpol/*` labels assigned, or replace it with an explicit default-deny policy:

```yaml
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: abcdesktop-default-deny
spec:
  endpointSelector: {}
  ingress:
  - {} # Replace with empty list [] to enforce default-deny ingress
  egress: [] # Enforce default-deny egress
```

#### 2. Exclude Internal CIDRs from External Internet Egress (`toCIDRSet`)
In `https-permits`, `ocuser-rights`, `ocapplications-permits`, and `pyos-rights`, uncomment and enforce `toCIDRSet` exclusions so user pods cannot reach private networks, Kubernetes pod/service CIDRs, or cloud metadata services:

```yaml
  egress:
  - toCIDRSet:
    - cidr: 0.0.0.0/0
      except:
      - 10.0.0.0/8
      - 172.16.0.0/12
      - 192.168.0.0/16
      - 169.254.169.254/32 # Block Cloud Instance Metadata (IMDS)
    toPorts:
    - ports:
      - port: "443"
        protocol: TCP
```

#### 3. Restrict DNS Egress Strictly to CoreDNS (`coredns-permits`)
Uncomment the `toEndpoints` block in `coredns-permits` (and apply the same pattern to `ocuser-rights` and `ocapplications-permits`) so DNS queries only go to the cluster DNS pods:

```yaml
  egress:
  - toEndpoints:
    - matchLabels:
        "k8s:io.kubernetes.pod.namespace": kube-system
        k8s-app: kube-dns
    toPorts:
    - ports:
      - port: "53"
        protocol: TCP
      - port: "53"
        protocol: UDP
```

#### 4. Tighten Directory, Storage, and Edge Policies
- **LDAP (`ldap-permits` / `ldap-rights`):** Remove demo ports `10389` and `10636`, disable cleartext `389/TCP` in favor of LDAPS (`636/TCP`), and restrict `ldap-rights` ingress strictly to `fromEndpoints` matching `netpol/ldaps: 'true'`.
- **Storage (`storage-permits`):** Replace `0.0.0.0/0` with the specific IP addresses or subnet CIDRs of your enterprise NAS / SMB / NFS servers.
- **Router (`router-rights`):** Restrict ingress sources using `fromEntities: ["ingress"]` or `fromCIDRSet` matching your external load balancer / reverse proxy subnet.
