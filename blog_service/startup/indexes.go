package startup

import (
	blog "gomicro/blog-service/api/blog/model"
	"github.com/afteracademy/goserve/v2/mongo"
)

func EnsureDbIndexes(db mongo.Database) {
	go mongo.Document[blog.Blog](&blog.Blog{}).EnsureIndexes(db)
}
