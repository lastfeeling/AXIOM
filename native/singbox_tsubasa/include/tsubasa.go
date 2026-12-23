//go:build with_tsubasa

package include

import (
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/protocol/tsubasa"
)

func registerTsubasaOutbound(registry *outbound.Registry) {
	tsubasa.RegisterOutbound(registry)
}
