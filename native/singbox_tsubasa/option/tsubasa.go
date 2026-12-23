package option

import "github.com/sagernet/sing/common/json/badoption"

type TsubasaOutboundOptions struct {
	DialerOptions
	ServerOptions
	Network    NetworkList        `json:"network,omitempty"`
	Password   string             `json:"password,omitempty"`
	FEC        *bool              `json:"fec,omitempty"`
	HARQ       *bool              `json:"harq,omitempty"`
	Obfs       bool               `json:"obfs,omitempty"`
	ObfsPrefix string             `json:"obfs_prefix,omitempty"`
	Look       string             `json:"look,omitempty"`
	LookName   string             `json:"look_name,omitempty"`
	Paths      int                `json:"paths,omitempty"`
	MTU        int                `json:"mtu,omitempty"`
	Transport  string             `json:"transport,omitempty"`
	Hop        badoption.Duration `json:"hop,omitempty"`
}
