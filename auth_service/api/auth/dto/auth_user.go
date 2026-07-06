package dto

import (
	userdto "gomicro/auth-service/api/user/dto"
	"gomicro/auth-service/api/user/model"
)

type UserAuth struct {
	User   *userdto.UserPrivate `json:"user" validate:"required"`
	Tokens *Tokens              `json:"tokens" validate:"required"`
}

func NewUserAuth(user *model.User, tokens *Tokens) *UserAuth {
	return &UserAuth{
		User:   userdto.NewUserPrivate(user),
		Tokens: tokens,
	}
}
