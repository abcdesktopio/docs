# CiliumNetworkPolicy Architecture & Security Audit for abcdesktop (v4.5)

## 1. Overview & Design Philosophy

The `netpol-ciliumnetworkpolicy-4.5.yaml` manifest defines the micro-segmentation and network traffic rules for **abcdesktop** running on Kubernetes with the **Cilium CNI** (`cilium.io/v2`). 

Rather than relying purely on static pod-to-pod selectors, the configuration adopts a **Role-Based / Capability-Based Labeling Model** split into two distinct policy types:

* **`*-rights` (Ingress / Target Policies):** Attached to destination workloads (identified by `run: <service>-od` or `type: x11server`). They define *who* is permitted to talk to the service and on *which* ports.
* **`*-permits` (Egress / Client Policies):** Attached to source pods via capability labels (`netpol/<capability>: 'true'`). Granting a pod a label like `netpol/mongodb: 'true'` automatically authorizes its outbound traffic to the MongoDB service on TCP port `27017`.

---

## 2. Global Baseline Policy

### `abcdesktop-rights`

* **Endpoint Selector:** `{}` (Matches **all** endpoints in the namespace).
* **Ingress:** `- {}` (Allows **all** inbound traffic from any source).
* **Egress:** `- {}` (Allows **all** outbound traffic to any destination).

> **CRITICAL ARCHITECTURAL NOTE:** In Cilium, network policies operate on an **additive allow-list** basis. Once any policy selects an endpoint, default-deny is enforced *unless* a rule explicitly allows traffic. Because `abcdesktop-rights` selects `{}` (every pod in the namespace) and specifies empty allow-all rules (`- {}`) for both ingress and egress, **it currently overrides and neutralizes the restrictive enforcement of all other policies in this file** (acting as a permissive/audit-mode baseline until removed or tightened).

---

## 3. Core Infrastructure & Data Store Policies

These services follow a strict symmetric pairing between `*-rights` (server ingress) and `*-permits` (client egress), alongside Prometheus/monitoring scraping access from the `kube-monitor` namespace (`netpol/metrics: 'true'`).

| Component | Server Label (`*-rights`) | Client Label (`*-permits`) | Port / Protocol | Monitoring (`kube-monitor`) |
| :--- | :--- | :--- | :--- | :--- |
| **Memcached** | `run: memcached-od` | `netpol/memcached: 'true'` | `11211 / TCP` | Allowed (`netpol/metrics: 'true'`) |
| **MongoDB** | `run: mongodb-od` | `netpol/mongodb: 'true'` | `27017 / TCP` | Allowed (`netpol/metrics: 'true'`) |
| **Console** | `run: console-od` | `netpol/console: 'true'` | `8000 / TCP` | Not configured |
| **Speedtest** | `run: speedtest-od` | `netpol/speedtest: 'true'` | `8080 / TCP` | Allowed (`netpol/metrics: 'true'`) |

### `pyos` (Control Plane / Orchestrator)

* **`pyos-rights` (`run: pyos-od`):**
  * **Ingress:** Accepts TCP `8000` from pods labeled `netpol/pyos: 'true'` and `kube-monitor` metrics scrapers.
  * **Egress:** Explicitly allows TCP `8000` to `netpol/pyos: 'true'` (for inter-instance state syncing) and TCP `443` to `0.0.0.0/0` (for external OAuth providers).
* **`pyos-permits` (`netpol/pyos: 'true'`):**
  * **Egress:** Allows clients to reach `run: pyos-od` on TCP `8000`.

---

## 4. Ingress Routing & Reverse Proxy Layer

### `router` & `nginx`
* **`router-rights` (`run: router-od`):**
  * **Ingress:** Allows inbound traffic on TCP `8443` and TCP `8000` from **any** source (note: the stricter `fromEndpoints` restriction is commented out in the manifest).
* **`router-permits` (`netpol/router: 'true'`):**
  * **Egress:** Allows outbound connections to `run: nginx-od` on TCP `8000`.
* **`nginx-rights` (`run: nginx-od`):**
  * **Ingress:** Allows TCP `8000` and `8443` only from pods in the `abcdesktop` namespace with `netpol/nginx: 'true'`, or metrics scrapers from `kube-monitor`.
* **`nginx-permits` (`netpol/nginx: 'true'`):**
  * **Egress:** Allows outbound connections to `run: nginx-od` on TCP `8000`.

---

## 5. User Desktop & Application Pod Isolation

abcdesktop separates the user's graphical display server (`type: x11server`) from containerized applications (`netpol/ocapplication: 'true'`) and session proxies (`netpol/ocuser: 'true'`).

### `ocuser-rights` (`type: x11server`)
* **Ingress from Applications (`netpol/ocapplication: 'true'`):**
  * **TCP `6000`:** X11 display protocol rendering.
  * **TCP `4713`:** PulseAudio sound streaming.
  * **TCP `631`:** CUPS printing daemon.
* **Ingress from User Session Proxies (`netpol/ocuser: 'true'`):**
  * **TCP `6081`:** VNC / Websockify HTML5 display stream.
  * **TCP `29780–29789`:** Reserved dynamic node port range.
* **Egress (Direct Internet & Auth Access):**
  * **Port `53` (ANY):** DNS resolution.
  * **Port `80` (TCP) & `443` (ANY):** Web browsing (HTTP/HTTPS/HTTP3).
  * **Port `88` (ANY):** Kerberos KDC authentication.

### `ocapplications-permits` (`netpol/ocapplication: 'true'`)
* **Egress to `type: x11server`:** TCP `6000` (X11), `4713` (PulseAudio), `631` (CUPS).
* **Egress to Any Destination:** Port `53` (ANY), `443` (ANY), `80` (TCP), `88` (ANY).

### `ocuser-permits` (`netpol/ocuser: 'true'`)
* **Egress to `type: x11server`:** TCP `6081` (Websockify), `29780–29789` (reserved), and `631` (CUPS).

---

## 6. External Services, Cluster API & Observability Permits

These policies attach to pods via capability labels to grant outbound access to external infrastructure or cluster-level services:

* **`coredns-permits` (`netpol/dns: 'true'`):** Egress to TCP/UDP `53` (unrestricted destination; `kube-system` restriction is commented out).
* **`apiserver-permits` (`netpol/api: 'true'`):** Egress to the `kube-apiserver` entity on TCP `6443` / `8443`, plus CIDR `10.96.0.0/12` on TCP `443` (used by `pyos` to spawn and manage user desktop pods).
* **`authentication-permits` (`netpol/auth: 'true'`):** Egress to TCP `443` (OAuth) and Port `88` ANY (Kerberos).
* **`ldap-permits` (`netpol/ldaps: 'true'`) & `ldap-rights` (`run: openldap-od`):** Egress/Ingress on TCP `389` (LDAP), `636` (LDAPS), and demo ports `10389` / `10636`.
* **`smtp-permits` (`netpol/smtp: 'true'`):** Egress to TCP `25`, `587`, and `465` for outbound email delivery.
* **`https-permits` (`netpol/https: 'true'`):** Egress to `0.0.0.0/0` on TCP `443` and UDP `443` (QUIC / HTTP/3).
* **`storage-permits` (`netpol/cifs: 'true'`):** Egress to `0.0.0.0/0` for SMB/CIFS (`137/UDP`, `138/UDP`, `139/TCP`, `445/TCP`) and NFS (`2049/TCP`).
* **`graylog-permits` (`netpol/graylog: 'true'`):** Egress to `k8s-app: graylog` in namespace `kube-monitor` on UDP `1514` (Syslog) and TCP `12201` (GELF).

---

## 7. Network Flow Diagrams (Mermaid)

### 7.1 Control Plane, Routing & Backend Services

```mermaid
flowchart LR
    Client([External User / Browser]) -->|TCP 8000, 8443| Router[router-od]
    
    subgraph abcdesktop Namespace
        Router -->|TCP 8000| Nginx[nginx-od]
        Nginx -->|TCP 8000| PyOS[pyos-od]
        Nginx -->|TCP 8000| Console[console-od]
        Nginx -->|TCP 8080| Speedtest[speedtest-od]
        
        PyOS <-->|TCP 8000 Sync| PyOS
        PyOS -->|TCP 11211| Memcached[memcached-od]
        PyOS -->|TCP 27017| MongoDB[mongodb-od]
        PyOS -->|TCP 389, 636| OpenLDAP[openldap-od]
    end

    subgraph Cluster & External
        PyOS -->|TCP 6443, 8443, 443| K8sAPI[(kube-apiserver)]
        PyOS -->|TCP 443| OAuth([External OAuth / Internet])
        PyOS -->|UDP 1514, TCP 12201| Graylog[Graylog in kube-monitor]
        Prom[Prometheus in kube-monitor] -->|Scrape Metrics| Nginx & PyOS & Memcached & MongoDB & Speedtest
    end
```

### 7.2 User Desktop Session & X11 Application Flows

```mermaid
flowchart TB
    subgraph User Session Pods
        Proxy["Session Proxy
(netpol/ocuser: 'true')"]
        X11["Graphical Desktop
(type: 'x11server')"]
        App["Containerized App
(netpol/ocapplication: 'true')"]
    end

    Proxy -->|TCP 6081 VNC/Websockify
TCP 29780-29789 Reserved
TCP 631 CUPS| X11
    App -->|TCP 6000 X11 Display
TCP 4713 PulseAudio
TCP 631 CUPS| X11

    subgraph External & Infrastructure
        DNS[(DNS Servers :53)]
        Web([Internet HTTP/HTTPS :80, :443])
        KDC[(Kerberos KDC :88)]
        Storage[(SMB/CIFS :445 / NFS :2049)]
    end

    X11 -->|Port 53, 80, 443, 88| DNS & Web & KDC
    App -->|Port 53, 80, 443, 88| DNS & Web & KDC
    X11 -.->|If netpol/cifs: 'true'| Storage
```

---

## 8. Security Audit & Hardening Recommendations

While the policy architecture uses clean capability-based decoupling, several rules introduce significant security risks in a multi-tenant or production environment.

### High-Severity Findings

1. **Global Allow-All Policy Disables Enforcement (`abcdesktop-rights`)**
   * **Risk:** `abcdesktop-rights` selects all pods (`endpointSelector: {}`) and permits all ingress and egress (`- {}`). In Cilium, this completely neutralizes every other network policy in the namespace, leaving east-west traffic unrestricted.
   * **Hardening:** Delete `abcdesktop-rights` once all pods are verified to have their required `netpol/*` labels, transitioning the namespace to true **Default-Deny**.

2. **Unrestricted Egress to Private Cluster CIDRs (`0.0.0.0/0`)**
   * **Risk:** Policies such as `https-permits`, `storage-permits`, `pyos-rights`, `ocuser-rights`, and `ocapplications-permits` allow outbound traffic to `0.0.0.0/0` (or omit `toCIDRSet` entirely). A compromised user desktop (`x11server`) or application pod (`ocapplication`) can scan and connect to internal Kubernetes pod networks (`10.244.0.0/16`), service CIDRs, node IPs, or cloud metadata endpoints (`169.254.169.254`) on ports `80`, `443`, `445`, or `2049`.
   * **Hardening:** Uncomment and enforce `toCIDRSet` blocks with `except:` rules excluding internal pod/service/node CIDRs and link-local metadata ranges (`169.254.0.0/16`), or use Cilium `toEntities: ["world"]` for internet-only traffic.

3. **Unauthenticated X11 TCP Exposure (`ocuser-rights`)**
   * **Risk:** `ocuser-rights` opens TCP port `6000` (raw X11) to any pod carrying `netpol/ocapplication: 'true'`. Because X11 lacks built-in transport encryption and strong per-client isolation, a rogue or compromised application pod could potentially sniff keystrokes or inject X11 events into the user's desktop session if MIT-MAGIC-COOKIE protections are bypassed.
   * **Hardening:** Ensure strict Xauthority cookie generation per container, and isolate user namespaces or enforce strict pod-level label matching (e.g., matching a unique session ID label) so an app from User A cannot reach User B's `x11server` pod.

### Medium-Severity Findings

4. **Cross-Tenant Lateral Movement Between User Sessions**
   * **Risk:** `ocuser-permits` allows any pod with `netpol/ocuser: 'true'` to connect to *any* pod with `type: 'x11server'` on ports `6081` and `29780–29789`. Similarly, `ocapplications-permits` allows any app pod to reach *any* `x11server` pod. If multiple users run in the same namespace, pods are not isolated per user session.
   * **Hardening:** Deploy each user session in a dedicated namespace or enforce matching session/user labels via Cilium `CiliumClusterwideNetworkPolicy` / admission webhooks.

5. **Overly Permissive `router-rights` and `router-permits` Mismatch**
   * **Risk:** `router-rights` accepts ingress on ports `8000` and `8443` from *any* source (`fromEndpoints` is commented out). Furthermore, `router-permits` grants `netpol/router: 'true'` egress to `run: nginx-od`, whereas `nginx-rights` requires the source pod to have `netpol/nginx: 'true'`—creating a policy mismatch once `abcdesktop-rights` is removed.
   * **Hardening:** Restrict `router-rights` ingress strictly to the Ingress Controller / LoadBalancer entities, and align `router-permits` and `nginx-rights` labels so `router-od` is explicitly authorized by `nginx-rights`.

6. **Broad DNS, LDAP, and SMTP Egress Targets**
   * **Risk:** `coredns-permits`, `ldap-permits`, and `smtp-permits` specify `toPorts` without `toEndpoints` or `toCIDRSet`, permitting connections to any IP on ports `53`, `389/636`, and `25/465/587`. Unconstrained DNS (`53`) enables DNS tunneling/exfiltration, and open port `25` enables spam relay abuse from compromised pods.
   * **Hardening:** Scope `coredns-permits` strictly to `k8s-app: kube-dns` in `kube-system` (as noted in the manifest comments), and restrict LDAP and SMTP egress to explicit internal directory/mail server IPs or FQDNs (`toFQDNs`).

7. **Cleartext & Demo Ports Enabled in Production Manifest**
   * **Risk:** `ldap-permits` and `ldap-rights` allow plaintext LDAP (`389`) and demo ports (`10389`, `10636`). `ocuser-rights` and `ocapplications-permits` allow plaintext HTTP (`80`).
   * **Hardening:** Remove demo ports (`10389`, `10636`) and deprecate plaintext `389` in favor of LDAPS (`636`).
