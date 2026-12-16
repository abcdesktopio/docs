---
title: Install Kubernetes Network Policies or Cilium Network Policies for abcdesktop.io | abcdesktop.io
description: Deploy Kubernetes NetworkPolicy objects to enforce traffic isolation between abcdesktop.io pods, implementing a default-deny posture with explicit allowlists.
keywords: NetworkPolicy, network policy, traffic isolation, default-deny, Kubernetes, security, abcdesktop, Calico, Cilium
tags:
  - install
  - netpol
  - network
  - policy
  - AD
  - security
  - NetworkPolicy
  - Cilium
  - installation
---

# Install `network policies`

## Choose to install `default network policies` or `cilium network policies`

### To install the default `netpol-default-{{ abcdesktop.latest_release }}.yaml` file

Apply the network policies to the `abcdesktop` namespace, run the following command:

```bash
kubectl create -f https://raw.githubusercontent.com/abcdesktopio/conf/main/kubernetes/netpol-default-{{ abcdesktop.latest_release }}.yaml -n abcdesktop
```

```
networkpolicy.networking.k8s.io/abcdesktop-rights created
networkpolicy.networking.k8s.io/memcached-rights created
networkpolicy.networking.k8s.io/memcached-permits created
networkpolicy.networking.k8s.io/mongodb-rights created
networkpolicy.networking.k8s.io/mongodb-permits created
networkpolicy.networking.k8s.io/console-rights created
networkpolicy.networking.k8s.io/console-permits created
networkpolicy.networking.k8s.io/speedtest-rights created
networkpolicy.networking.k8s.io/speedtest-permits created
networkpolicy.networking.k8s.io/pyos-rights created
networkpolicy.networking.k8s.io/pyos-permits created
networkpolicy.networking.k8s.io/router-rights created
networkpolicy.networking.k8s.io/router-permits created
networkpolicy.networking.k8s.io/nginx-rights created
networkpolicy.networking.k8s.io/nginx-permits created
networkpolicy.networking.k8s.io/ocapplications-permits created
networkpolicy.networking.k8s.io/ocuser-rights created
networkpolicy.networking.k8s.io/ocuser-permits created
networkpolicy.networking.k8s.io/authentication-permits created
networkpolicy.networking.k8s.io/ldap-permits created
networkpolicy.networking.k8s.io/ldap-rights created
networkpolicy.networking.k8s.io/smtp-permits created
networkpolicy.networking.k8s.io/https-permits created
networkpolicy.networking.k8s.io/storage-permits created
networkpolicy.networking.k8s.io/coredns-permits created
networkpolicy.networking.k8s.io/apiserver-permits created
networkpolicy.networking.k8s.io/graylog-permits created
```

### To install the cilium `netpol-ciliumnetworkpolicy-{{ abcdesktop.latest_release }}.yaml` file

Apply the network policies to the `abcdesktop` namespace, run the following command:

```bash
kubectl create -f https://raw.githubusercontent.com/abcdesktopio/conf/main/kubernetes/netpol-ciliumnetworkpolicy-{{ abcdesktop.latest_release }}.yaml -n abcdesktop
```

The command returns:

```
ciliumnetworkpolicy.cilium.io/abcdesktop-rights created
ciliumnetworkpolicy.cilium.io/memcached-rights created
ciliumnetworkpolicy.cilium.io/memcached-permits created
ciliumnetworkpolicy.cilium.io/mongodb-rights created
ciliumnetworkpolicy.cilium.io/mongodb-permits created
ciliumnetworkpolicy.cilium.io/console-rights created
ciliumnetworkpolicy.cilium.io/console-permits created
ciliumnetworkpolicy.cilium.io/speedtest-rights created
ciliumnetworkpolicy.cilium.io/speedtest-permits created
ciliumnetworkpolicy.cilium.io/pyos-rights created
ciliumnetworkpolicy.cilium.io/pyos-permits created
ciliumnetworkpolicy.cilium.io/router-rights created
ciliumnetworkpolicy.cilium.io/router-permits created
ciliumnetworkpolicy.cilium.io/nginx-rights created
ciliumnetworkpolicy.cilium.io/nginx-permits created
ciliumnetworkpolicy.cilium.io/ocapplications-permits created
ciliumnetworkpolicy.cilium.io/ocuser-rights created
ciliumnetworkpolicy.cilium.io/ocuser-permits created
ciliumnetworkpolicy.cilium.io/authentication-permits created
ciliumnetworkpolicy.cilium.io/ldap-permits created
ciliumnetworkpolicy.cilium.io/ldap-rights created
ciliumnetworkpolicy.cilium.io/smtp-permits created
ciliumnetworkpolicy.cilium.io/https-permits created
ciliumnetworkpolicy.cilium.io/storage-permits created
ciliumnetworkpolicy.cilium.io/coredns-permits created
ciliumnetworkpolicy.cilium.io/apiserver-permits created
ciliumnetworkpolicy.cilium.io/graylog-permits created
```


## Test the network policies (default and cilium)

- Log in to your abcdesktop instance.
- Open a web shell and run the following curl command:

```bash
curl http://pyos.abcdesktop.svc.cluster.local:8000/API/manager/images
```

This HTTP request is denied by the network policy. The following error message should appear:

```
curl: (28) Failed to connect to pyos.abcdesktop.svc.cluster.local port 8000 after 130290 ms: Couldn't connect to server
```


![http request is denied](../../../img/netpol.denied.http.png)

The error message confirms that the user's pod cannot reach `https://pyos.abcdesktop.svc.cluster.local:8000/API`, as expected when network policies are enforced.
