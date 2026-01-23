# Gateway API CRDs Helm Chart

This chart packages the official [Gateway API](https://gateway-api.sigs.k8s.io/) Custom Resource Definitions for deployment in air-gap environments.

## Usage

This chart is automatically deployed by the Genesis Platform Blueprint when `gateway-api.crds.enabled` is set to `true`.

## Updating CRDs

To update the Gateway API CRDs to a new version:

```bash
# Standard CRDs (stable resources only)
make package-gateway-api-crds VERSION=1.4.1 VARIANT=standard

# Experimental CRDs (includes experimental resources like TCPRoute, TLSRoute, etc.)
make package-gateway-api-crds VERSION=1.4.1 VARIANT=experimental
```

This will:
1. Download CRDs from the official Gateway API release
2. Package them into a Helm chart
3. Place the `.tgz` file in `bootstrap/oci-repos/packages/`

## Variants

- **standard**: Includes only stable Gateway API resources (Gateway, GatewayClass, HTTPRoute, ReferenceGrant)
- **experimental**: Includes all resources including experimental ones (TCPRoute, TLSRoute, UDPRoute, GRPCRoute, BackendTLSPolicy, etc.)

## Source

CRDs are sourced from: https://github.com/kubernetes-sigs/gateway-api/releases
